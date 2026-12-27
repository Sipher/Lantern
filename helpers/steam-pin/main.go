//go:build windows

// Types a Family View PIN into Steam's main window, inside Lantern's Windows environment.
//
// The PIN comes over standard input and is never written anywhere. Nothing is typed unless exactly one
// window is Steam's and it is the one in front, and that is checked again before every key. Enter is only
// sent after all four digits. The caller has already seen in Steam's log that its PIN field just opened.
//
// Exit codes: 0 typed, 2 no valid PIN, 3 no single Steam window, 4 not in front, 5 lost the front while typing.
package main

import (
	"io"
	"os"
	"strings"
	"syscall"
	"time"
	"unsafe"
)

var (
	user32                   = syscall.NewLazyDLL("user32.dll")
	kernel32                 = syscall.NewLazyDLL("kernel32.dll")
	enumWindows              = user32.NewProc("EnumWindows")
	isWindowVisible          = user32.NewProc("IsWindowVisible")
	getWindowText            = user32.NewProc("GetWindowTextW")
	getWindowThreadProcessID = user32.NewProc("GetWindowThreadProcessId")
	getForegroundWindow      = user32.NewProc("GetForegroundWindow")
	sendInput                = user32.NewProc("SendInput")
	vkKeyScan                = user32.NewProc("VkKeyScanW")
	mapVirtualKey            = user32.NewProc("MapVirtualKeyW")
	getWindowRect            = user32.NewProc("GetWindowRect")
	setCursorPos             = user32.NewProc("SetCursorPos")
	getGUIThreadInfo         = user32.NewProc("GetGUIThreadInfo")
	getClassName             = user32.NewProc("GetClassNameW")
	openProcess              = kernel32.NewProc("OpenProcess")
	queryImageName           = kernel32.NewProc("QueryFullProcessImageNameW")
)

// INPUT for a key on 64-bit Windows, padded to the size of its largest member.
type keyInput struct {
	kind uint32
	_    uint32
	vk   uint16
	scan uint16
	flag uint32
	time uint32
	_    uint32
	info uintptr
	_    [8]byte
}

type mouseInput struct {
	kind   uint32
	_      uint32
	dx, dy int32
	data   uint32
	flag   uint32
	time   uint32
	_      uint32
	info   uintptr
}

type threadInfo struct {
	size, flags                                   uint32
	active, focus, capture, menu, moveSize, caret uintptr
	rect                                          [4]int32
}

const keyUp = 2

func program(window uintptr) string {
	var pid uint32
	getWindowThreadProcessID.Call(window, uintptr(unsafe.Pointer(&pid)))
	process, _, _ := openProcess.Call(0x1000, 0, uintptr(pid)) // PROCESS_QUERY_LIMITED_INFORMATION
	if process == 0 {
		return ""
	}
	defer syscall.CloseHandle(syscall.Handle(process))
	var name [1024]uint16
	size := uint32(len(name))
	if ok, _, _ := queryImageName.Call(process, 0, uintptr(unsafe.Pointer(&name[0])), uintptr(unsafe.Pointer(&size))); ok == 0 {
		return ""
	}
	return strings.ToLower(syscall.UTF16ToString(name[:]))
}

func isSteam(window uintptr) bool {
	if visible, _, _ := isWindowVisible.Call(window); visible == 0 {
		return false
	}
	var title [64]uint16
	getWindowText.Call(window, uintptr(unsafe.Pointer(&title[0])), uintptr(len(title)))
	if syscall.UTF16ToString(title[:]) != "Steam" {
		return false
	}
	path := program(window)
	return strings.HasSuffix(path, `\steamwebhelper.exe`) && strings.Contains(path, `\steam\bin\cef\`)
}

func key(vk, scan uint16, flag uint32) bool {
	k := keyInput{kind: 1, vk: vk, scan: scan, flag: flag}
	sent, _, _ := sendInput.Call(1, uintptr(unsafe.Pointer(&k)), unsafe.Sizeof(k))
	return sent == 1
}

// Held for a moment, like a finger does. Steam looks for keys once per drawn picture.
func press(vk, scan uint16) bool {
	if !key(vk, scan, 0) {
		return false
	}
	time.Sleep(30 * time.Millisecond)
	return key(vk, scan, keyUp)
}

// The digit's key in the top row of whatever keyboard layout is on. Not the number pad: with Num Lock off,
// as it is on a Mac, Steam may take those for Home, End and the arrows.
func pressDigit(digit byte) bool {
	found, _, _ := vkKeyScan.Call(uintptr(digit))
	if int16(found) == -1 {
		return false
	}
	scan, _, _ := mapVirtualKey.Call(found&0xFF, 0)
	shift := found&0x100 != 0
	if shift && !key(0x10, 0x2A, 0) {
		return false
	}
	ok := press(uint16(found&0xFF), uint16(scan))
	if shift {
		key(0x10, 0x2A, keyUp)
	}
	return ok
}

// Steam draws its PIN box in the middle of its window, with the field a little below the centre. The keyboard
// can be with one of Steam's inner windows, and a click brings it to the field. Twice, because an open menu
// takes the first one.
func clickField(window uintptr) bool {
	var r [4]int32
	if ok, _, _ := getWindowRect.Call(window, uintptr(unsafe.Pointer(&r[0]))); ok == 0 {
		return false
	}
	for i := 0; i < 2; i++ {
		if !inFront(window) {
			return false
		}
		setCursorPos.Call(uintptr((r[0]+r[2])/2), uintptr((r[1]+r[3])/2+17))
		time.Sleep(60 * time.Millisecond)
		for _, flag := range [2]uint32{2, 4} { // left button down, up
			m := mouseInput{flag: flag}
			sendInput.Call(1, uintptr(unsafe.Pointer(&m)), unsafe.Sizeof(m))
			time.Sleep(40 * time.Millisecond)
		}
		time.Sleep(250 * time.Millisecond)
	}
	return true
}

// The kind of window that gets the keys, for Lantern's log. Says nothing about what is typed.
func keyboardOwner(window uintptr) string {
	thread, _, _ := getWindowThreadProcessID.Call(window, 0)
	info := threadInfo{}
	info.size = uint32(unsafe.Sizeof(info))
	if ok, _, _ := getGUIThreadInfo.Call(thread, uintptr(unsafe.Pointer(&info))); ok == 0 || info.focus == 0 {
		return "none"
	}
	if info.focus == window {
		return "steam"
	}
	var class [64]uint16
	getClassName.Call(info.focus, uintptr(unsafe.Pointer(&class[0])), uintptr(len(class)))
	return syscall.UTF16ToString(class[:])
}

func inFront(window uintptr) bool {
	front, _, _ := getForegroundWindow.Call()
	return front == window
}

func main() {
	pin, err := io.ReadAll(io.LimitReader(os.Stdin, 16))
	if err != nil || len(pin) != 4 {
		os.Exit(2)
	}
	for _, digit := range pin {
		if digit < '0' || digit > '9' {
			os.Exit(2)
		}
	}
	var found []uintptr
	enumWindows.Call(syscall.NewCallback(func(window, _ uintptr) uintptr {
		if isSteam(window) {
			found = append(found, window)
		}
		return 1
	}), 0)
	if len(found) != 1 {
		os.Exit(3)
	}
	steam := found[0]
	// Steam comes to the front by itself when it is asked for a page. It is never pushed there.
	for i := 0; !inFront(steam); i++ {
		if i == 60 {
			os.Exit(4)
		}
		time.Sleep(50 * time.Millisecond)
	}
	before := keyboardOwner(steam)
	if !clickField(steam) {
		os.Exit(4)
	}
	os.Stdout.WriteString("keyboard " + before + ", after the click " + keyboardOwner(steam) + "\n")
	for i, digit := range pin {
		if !inFront(steam) || !pressDigit(digit) {
			if i == 0 {
				os.Exit(4)
			}
			os.Exit(5)
		}
		time.Sleep(60 * time.Millisecond)
	}
	time.Sleep(150 * time.Millisecond) // OK wakes up with the fourth digit, and Enter counts as OK
	if !inFront(steam) || !press(0x0D, 0x1C) {
		os.Exit(5)
	}
}
