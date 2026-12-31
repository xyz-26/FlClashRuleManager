//go:build windows

package tray

import (
	_ "embed"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

//go:embed app.ico
var appIconICO []byte

var (
	user32   = windows.NewLazySystemDLL("user32.dll")
	shell32  = windows.NewLazySystemDLL("shell32.dll")
	kernel32 = windows.NewLazySystemDLL("kernel32.dll")

	procRegisterClassExW    = user32.NewProc("RegisterClassExW")
	procCreateWindowExW     = user32.NewProc("CreateWindowExW")
	procDefWindowProcW      = user32.NewProc("DefWindowProcW")
	procGetMessageW         = user32.NewProc("GetMessageW")
	procTranslateMessage    = user32.NewProc("TranslateMessage")
	procDispatchMessageW    = user32.NewProc("DispatchMessageW")
	procPostQuitMessage     = user32.NewProc("PostQuitMessage")
	procLoadIconW           = user32.NewProc("LoadIconW")
	procLoadImageW          = user32.NewProc("LoadImageW")
	procDestroyIcon         = user32.NewProc("DestroyIcon")
	procGetSystemMetrics    = user32.NewProc("GetSystemMetrics")
	procCreatePopupMenu     = user32.NewProc("CreatePopupMenu")
	procAppendMenuW         = user32.NewProc("AppendMenuW")
	procTrackPopupMenu      = user32.NewProc("TrackPopupMenu")
	procDestroyMenu         = user32.NewProc("DestroyMenu")
	procSetForegroundWindow = user32.NewProc("SetForegroundWindow")
	procGetCursorPos        = user32.NewProc("GetCursorPos")
	procShellNotifyIconW    = shell32.NewProc("Shell_NotifyIconW")
	procGetModuleHandleW    = kernel32.NewProc("GetModuleHandleW")
)

const (
	wmDestroy    = 0x0002
	wmCommand    = 0x0111
	wmUser       = 0x0400
	wmTrayIcon   = wmUser + 20
	wmLButtonUp  = 0x0202
	wmRButtonUp  = 0x0205
	wmLButtonDbl = 0x0203

	nimAdd    = 0x00000000
	nimDelete = 0x00000002

	nifMessage = 0x00000001
	nifIcon    = 0x00000002
	nifTip     = 0x00000004

	mfString    = 0x00000000
	mfSeparator = 0x00000800

	tpmRightButton = 0x0002
	tpmBottomAlign = 0x0020
	tpmReturnCmd   = 0x0100

	idiApplication = 32512
	imageIcon      = 1
	lrLoadFromFile = 0x00000010
	lrDefaultSize  = 0x00000040
	smCxSmIcon     = 49
	smCySmIcon     = 50

	menuOpenUI   = 1001
	menuOpenData = 1002
	menuQuit     = 1003
)

type wndClassExW struct {
	cbSize        uint32
	style         uint32
	lpfnWndProc   uintptr
	cbClsExtra    int32
	cbWndExtra    int32
	hInstance     uintptr
	hIcon         uintptr
	hCursor       uintptr
	hbrBackground uintptr
	lpszMenuName  *uint16
	lpszClassName *uint16
	hIconSm       uintptr
}

type point struct {
	x, y int32
}

type msg struct {
	hwnd    uintptr
	message uint32
	wParam  uintptr
	lParam  uintptr
	time    uint32
	pt      point
}

type notifyIconDataW struct {
	cbSize           uint32
	hWnd             uintptr
	uID              uint32
	uFlags           uint32
	uCallbackMessage uint32
	hIcon            uintptr
	szTip            [128]uint16
}

type Callbacks struct {
	OnOpenUI   func()
	OnOpenData func()
	OnQuit     func()
}

var (
	globalCallbacks Callbacks
	globalNID       notifyIconDataW
	trayStateMu     sync.Mutex
	trayIconActive  bool
	lastOpenUITime  time.Time
)

func triggerOpenUI() {
	trayStateMu.Lock()
	cb := globalCallbacks.OnOpenUI
	now := time.Now()
	if cb == nil || now.Sub(lastOpenUITime) < 600*time.Millisecond {
		trayStateMu.Unlock()
		return
	}
	lastOpenUITime = now
	trayStateMu.Unlock()
	go cb()
}

// Cleanup removes the tray icon safely at most once (e.g. on SIGTERM / Ctrl+C exit).
func Cleanup() {
	trayStateMu.Lock()
	if !trayIconActive {
		trayStateMu.Unlock()
		return
	}
	trayIconActive = false
	nid := globalNID
	trayStateMu.Unlock()
	procShellNotifyIconW.Call(nimDelete, uintptr(unsafe.Pointer(&nid)))
}

func OpenURL(u string) error {
	cmd := exec.Command("rundll32", "url.dll,FileProtocolHandler", u)
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true, CreationFlags: 0x08000000}
	return cmd.Start()
}

func OpenDirectory(dir string) error {
	cmd := exec.Command("explorer", dir)
	return cmd.Start()
}

func loadTrayIcons() (bigIcon, smallIcon uintptr, ownsBig, ownsSmall bool) {
	if len(appIconICO) > 0 {
		iconPath := filepath.Join(os.TempDir(), "flclash-rule-manager-tray.ico")
		if err := os.WriteFile(iconPath, appIconICO, 0o600); err == nil {
			if ptr, err := windows.UTF16PtrFromString(iconPath); err == nil {
				cx, _, _ := procGetSystemMetrics.Call(smCxSmIcon)
				cy, _, _ := procGetSystemMetrics.Call(smCySmIcon)
				if cx == 0 {
					cx = 16
				}
				if cy == 0 {
					cy = 16
				}
				sm, _, _ := procLoadImageW.Call(0, uintptr(unsafe.Pointer(ptr)), imageIcon, cx, cy, lrLoadFromFile)
				bg, _, _ := procLoadImageW.Call(0, uintptr(unsafe.Pointer(ptr)), imageIcon, 0, 0, lrLoadFromFile|lrDefaultSize)
				if sm != 0 {
					smallIcon = sm
					ownsSmall = true
				}
				if bg != 0 {
					bigIcon = bg
					ownsBig = true
				}
			}
		}
	}
	fallback, _, _ := procLoadIconW.Call(0, idiApplication)
	if bigIcon == 0 {
		bigIcon = fallback
	}
	if smallIcon == 0 {
		smallIcon = bigIcon
	}
	return bigIcon, smallIcon, ownsBig, ownsSmall
}

// Run blocks on the Win32 message loop for the system tray icon until Quit is clicked.
func Run(tooltip string, cb Callbacks) error {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	globalCallbacks = cb

	hInst, _, _ := procGetModuleHandleW.Call(0)
	className, _ := windows.UTF16PtrFromString("FlClashRuleManagerTrayWindow")
	bigIcon, smallIcon, ownsBig, ownsSmall := loadTrayIcons()
	defer func() {
		if ownsBig && bigIcon != 0 {
			procDestroyIcon.Call(bigIcon)
		}
		if ownsSmall && smallIcon != 0 && smallIcon != bigIcon {
			procDestroyIcon.Call(smallIcon)
		}
	}()

	wndProc := syscall.NewCallback(func(hwnd uintptr, message uint32, wParam, lParam uintptr) uintptr {
		switch message {
		case wmTrayIcon:
			switch lParam {
			case wmLButtonUp, wmLButtonDbl:
				triggerOpenUI()
			case wmRButtonUp:
				showContextMenu(hwnd)
			}
			return 0
		case wmCommand:
			switch wParam {
			case menuOpenUI:
				triggerOpenUI()
			case menuOpenData:
				if globalCallbacks.OnOpenData != nil {
					go globalCallbacks.OnOpenData()
				}
			case menuQuit:
				Cleanup()
				procPostQuitMessage.Call(0)
				if globalCallbacks.OnQuit != nil {
					go globalCallbacks.OnQuit()
				}
			}
			return 0
		case wmDestroy:
			Cleanup()
			procPostQuitMessage.Call(0)
			return 0
		}
		ret, _, _ := procDefWindowProcW.Call(hwnd, uintptr(message), wParam, lParam)
		return ret
	})

	wc := wndClassExW{
		cbSize:        uint32(unsafe.Sizeof(wndClassExW{})),
		lpfnWndProc:   wndProc,
		hInstance:     hInst,
		hIcon:         bigIcon,
		lpszClassName: className,
		hIconSm:       smallIcon,
	}
	procRegisterClassExW.Call(uintptr(unsafe.Pointer(&wc)))

	hwnd, _, err := procCreateWindowExW.Call(
		0,
		uintptr(unsafe.Pointer(className)),
		uintptr(unsafe.Pointer(className)),
		0, 0, 0, 0, 0,
		0, 0, hInst, 0,
	)
	if hwnd == 0 {
		return err
	}

	globalNID = notifyIconDataW{
		cbSize:           uint32(unsafe.Sizeof(notifyIconDataW{})),
		hWnd:             hwnd,
		uID:              1,
		uFlags:           nifMessage | nifIcon | nifTip,
		uCallbackMessage: wmTrayIcon,
		hIcon:            smallIcon,
	}
	tip, _ := windows.UTF16FromString(tooltip)
	copy(globalNID.szTip[:], tip)
	trayStateMu.Lock()
	trayIconActive = true
	trayStateMu.Unlock()
	defer Cleanup()
	procShellNotifyIconW.Call(nimAdd, uintptr(unsafe.Pointer(&globalNID)))

	var m msg
	for {
		ret, _, _ := procGetMessageW.Call(uintptr(unsafe.Pointer(&m)), 0, 0, 0)
		if int32(ret) <= 0 {
			break
		}
		procTranslateMessage.Call(uintptr(unsafe.Pointer(&m)))
		procDispatchMessageW.Call(uintptr(unsafe.Pointer(&m)))
	}
	return nil
}

func showContextMenu(hwnd uintptr) {
	menu, _, _ := procCreatePopupMenu.Call()
	if menu == 0 {
		return
	}
	defer procDestroyMenu.Call(menu)

	openLabel, _ := windows.UTF16PtrFromString("打开管理界面")
	dataLabel, _ := windows.UTF16PtrFromString("打开数据目录")
	quitLabel, _ := windows.UTF16PtrFromString("退出 FlClashRuleManager")

	procAppendMenuW.Call(menu, mfString, menuOpenUI, uintptr(unsafe.Pointer(openLabel)))
	procAppendMenuW.Call(menu, mfString, menuOpenData, uintptr(unsafe.Pointer(dataLabel)))
	procAppendMenuW.Call(menu, mfSeparator, 0, 0)
	procAppendMenuW.Call(menu, mfString, menuQuit, uintptr(unsafe.Pointer(quitLabel)))

	var pt point
	procGetCursorPos.Call(uintptr(unsafe.Pointer(&pt)))
	procSetForegroundWindow.Call(hwnd)
	cmd, _, _ := procTrackPopupMenu.Call(
		menu,
		tpmRightButton|tpmBottomAlign|tpmReturnCmd,
		uintptr(pt.x),
		uintptr(pt.y),
		0,
		hwnd,
		0,
	)
	if cmd != 0 {
		switch cmd {
		case menuOpenUI:
			triggerOpenUI()
		case menuOpenData:
			if globalCallbacks.OnOpenData != nil {
				go globalCallbacks.OnOpenData()
			}
		case menuQuit:
			Cleanup()
			procPostQuitMessage.Call(0)
			if globalCallbacks.OnQuit != nil {
				go globalCallbacks.OnQuit()
			}
		}
	}
}
