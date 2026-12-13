//go:build windows

package main

import (
	"fmt"
	"path/filepath"
	"sort"
	"strings"
	"syscall"
	"unsafe"
)

const (
	th32csSnapProcess  = 0x00000002
	th32csSnapModule   = 0x00000008
	th32csSnapModule32 = 0x00000010

	processVMRead           = 0x0010
	processVMWrite          = 0x0020
	processVMOperation      = 0x0008
	processQueryInformation = 0x0400

	memCommit  = 0x1000
	memPrivate = 0x20000
	memMapped  = 0x40000
	memImage   = 0x1000000

	pageNoAccess         = 0x01
	pageReadOnly         = 0x02
	pageReadWrite        = 0x04
	pageWriteCopy        = 0x08
	pageExecute          = 0x10
	pageExecuteRead      = 0x20
	pageExecuteReadWrite = 0x40
	pageExecuteWriteCopy = 0x80
	pageGuard            = 0x100
)

var (
	kernel32                 = syscall.NewLazyDLL("kernel32.dll")
	procCreateToolhelp32Snap = kernel32.NewProc("CreateToolhelp32Snapshot")
	procProcess32FirstW      = kernel32.NewProc("Process32FirstW")
	procProcess32NextW       = kernel32.NewProc("Process32NextW")
	procModule32FirstW       = kernel32.NewProc("Module32FirstW")
	procModule32NextW        = kernel32.NewProc("Module32NextW")
	procOpenProcess          = kernel32.NewProc("OpenProcess")
	procCloseHandle          = kernel32.NewProc("CloseHandle")
	procVirtualQueryEx       = kernel32.NewProc("VirtualQueryEx")
	procReadProcessMemory    = kernel32.NewProc("ReadProcessMemory")
	procWriteProcessMemory   = kernel32.NewProc("WriteProcessMemory")
	procQueryFullProcNameW   = kernel32.NewProc("QueryFullProcessImageNameW")
	procIsWow64Process       = kernel32.NewProc("IsWow64Process")
	procGetCurrentProcessId  = kernel32.NewProc("GetCurrentProcessId")
	procGetExitCodeProcess   = kernel32.NewProc("GetExitCodeProcess")
)

const stillActive = 259

type processEntry32W struct {
	Size              uint32
	CntUsage          uint32
	ProcessID         uint32
	DefaultHeapID     uintptr
	ModuleID          uint32
	CntThreads        uint32
	ParentProcessID   uint32
	PriClassBase      int32
	Flags             uint32
	ExeFile           [260]uint16
}

type moduleEntry32W struct {
	Size         uint32
	ModuleID     uint32
	ProcessID    uint32
	GlblcntUsage uint32
	ProccntUsage uint32
	ModBaseAddr  uintptr
	ModBaseSize  uint32
	HModule      uintptr
	Module       [256]uint16
	ExePath      [260]uint16
}

type memoryBasicInformation struct {
	BaseAddress       uintptr
	AllocationBase    uintptr
	AllocationProtect uint32
	PartitionID       uint16
	_pad0             uint16
	RegionSize        uintptr
	State             uint32
	Protect           uint32
	Type              uint32
	_pad1             uint32
}

type MemoryRegion struct {
	Base    uint64
	Size    uint64
	Protect uint32
	Type    uint32
}

type ProcessInfo struct {
	PID      uint32 `json:"pid"`
	Name     string `json:"name"`
	Path     string `json:"path,omitempty"`
	Is32Bit  bool   `json:"is32Bit"`
	IsSystem bool   `json:"isSystem"`
}

type ModuleInfo struct {
	Name string `json:"name"`
	Base uint64 `json:"base"`
	Size uint64 `json:"size"`
}

var wineSystemProcesses = map[string]bool{
	"services.exe":            true,
	"winedevice.exe":          true,
	"plugplay.exe":            true,
	"svchost.exe":             true,
	"rpcss.exe":               true,
	"explorer.exe":            true,
	"conhost.exe":             true,
	"start.exe":               true,
	"wineboot.exe":            true,
	"winemenubuilder.exe":     true,
	"tabtip.exe":              true,
	"rundll32.exe":            true,
	"msiexec.exe":             true,
	"unitycrashhandler64.exe": true,
	"unitycrashhandler32.exe": true,
	"tsmg-memhelper.exe":      true,
}

func currentPID() uint32 {
	r, _, _ := procGetCurrentProcessId.Call()
	return uint32(r)
}

func listProcesses() ([]ProcessInfo, error) {
	snap, _, err := procCreateToolhelp32Snap.Call(th32csSnapProcess, 0)
	if snap == 0 || snap == ^uintptr(0) {
		return nil, fmt.Errorf("CreateToolhelp32Snapshot failed: %v", err)
	}
	defer procCloseHandle.Call(snap)

	selfPID := currentPID()
	var entry processEntry32W
	entry.Size = uint32(unsafe.Sizeof(entry))

	r, _, _ := procProcess32FirstW.Call(snap, uintptr(unsafe.Pointer(&entry)))
	if r == 0 {
		return nil, nil
	}

	var list []ProcessInfo
	for {
		if entry.ProcessID != 0 && entry.ProcessID != selfPID {
			name := syscall.UTF16ToString(entry.ExeFile[:])
			lower := strings.ToLower(name)
			if lower != "tsmg-memhelper.exe" {
				info := ProcessInfo{
					PID:      entry.ProcessID,
					Name:     name,
					IsSystem: wineSystemProcesses[lower],
				}
				if h, ok := openProcessHandle(entry.ProcessID, processQueryInformation); ok {
					info.Path = queryProcessPath(h)
					info.Is32Bit = queryIsWow64(h)
					procCloseHandle.Call(h)
				}
				if info.Name == "" && info.Path != "" {
					info.Name = filepath.Base(info.Path)
				}
				list = append(list, info)
			}
		}
		r, _, _ = procProcess32NextW.Call(snap, uintptr(unsafe.Pointer(&entry)))
		if r == 0 {
			break
		}
	}

	sort.Slice(list, func(i, j int) bool {
		if list[i].IsSystem != list[j].IsSystem {
			return !list[i].IsSystem
		}
		if strings.ToLower(list[i].Name) != strings.ToLower(list[j].Name) {
			return strings.ToLower(list[i].Name) < strings.ToLower(list[j].Name)
		}
		return list[i].PID < list[j].PID
	})
	return list, nil
}

func openProcessHandle(pid uint32, access uint32) (uintptr, bool) {
	h, _, _ := procOpenProcess.Call(uintptr(access), 0, uintptr(pid))
	if h == 0 {
		return 0, false
	}
	return h, true
}

func openProcessRW(pid uint32) (uintptr, error) {
	access := uint32(processVMRead | processVMWrite | processVMOperation | processQueryInformation)
	h, _, err := procOpenProcess.Call(uintptr(access), 0, uintptr(pid))
	if h == 0 {
		return 0, fmt.Errorf("无法打开进程 %d：%v", pid, err)
	}
	return h, nil
}

func closeHandle(h uintptr) {
	if h != 0 {
		procCloseHandle.Call(h)
	}
}

func isProcessAlive(h uintptr) bool {
	if h == 0 {
		return false
	}
	var code uint32
	r, _, _ := procGetExitCodeProcess.Call(h, uintptr(unsafe.Pointer(&code)))
	return r != 0 && code == stillActive
}

func queryProcessPath(h uintptr) string {
	buf := make([]uint16, 1024)
	size := uint32(len(buf))
	r, _, _ := procQueryFullProcNameW.Call(h, 0, uintptr(unsafe.Pointer(&buf[0])), uintptr(unsafe.Pointer(&size)))
	if r == 0 || size == 0 {
		return ""
	}
	return syscall.UTF16ToString(buf[:size])
}

func queryIsWow64(h uintptr) bool {
	var wow64 int32
	r, _, _ := procIsWow64Process.Call(h, uintptr(unsafe.Pointer(&wow64)))
	return r != 0 && wow64 != 0
}

func listModules(pid uint32) []ModuleInfo {
	snap, _, _ := procCreateToolhelp32Snap.Call(th32csSnapModule|th32csSnapModule32, uintptr(pid))
	if snap == 0 || snap == ^uintptr(0) {
		return nil
	}
	defer procCloseHandle.Call(snap)

	var entry moduleEntry32W
	entry.Size = uint32(unsafe.Sizeof(entry))
	r, _, _ := procModule32FirstW.Call(snap, uintptr(unsafe.Pointer(&entry)))
	if r == 0 {
		return nil
	}

	var mods []ModuleInfo
	seen := make(map[uint64]bool)
	for {
		base := uint64(entry.ModBaseAddr)
		if !seen[base] {
			seen[base] = true
			mods = append(mods, ModuleInfo{
				Name: syscall.UTF16ToString(entry.Module[:]),
				Base: base,
				Size: uint64(entry.ModBaseSize),
			})
		}
		r, _, _ = procModule32NextW.Call(snap, uintptr(unsafe.Pointer(&entry)))
		if r == 0 {
			break
		}
	}
	sort.Slice(mods, func(i, j int) bool { return mods[i].Base < mods[j].Base })
	return mods
}

func isReadableProtect(p uint32, writableOnly bool) bool {
	if p == 0 || (p&pageGuard) != 0 || (p&pageNoAccess) != 0 {
		return false
	}
	base := p & 0xFF
	if writableOnly {
		return base == pageReadWrite || base == pageWriteCopy || base == pageExecuteReadWrite || base == pageExecuteWriteCopy
	}
	return base == pageReadOnly || base == pageReadWrite || base == pageWriteCopy ||
		base == pageExecuteRead || base == pageExecuteReadWrite || base == pageExecuteWriteCopy
}

func enumerateRegions(h uintptr, writableOnly bool) []MemoryRegion {
	var regions []MemoryRegion
	var addr uintptr = 0x10000
	// 用户态地址空间上限（x86_64 Windows 为 0x7FFFFFFF0000）。
	const maxAddr uintptr = 0x7FFFFFFE0000
	var mbi memoryBasicInformation
	mbiSize := unsafe.Sizeof(mbi)

	for addr < maxAddr {
		r, _, _ := procVirtualQueryEx.Call(h, addr, uintptr(unsafe.Pointer(&mbi)), mbiSize)
		if r == 0 {
			break
		}
		if mbi.RegionSize == 0 {
			break
		}
		if mbi.State == memCommit &&
			(mbi.Type == memPrivate || mbi.Type == memImage || mbi.Type == memMapped) &&
			isReadableProtect(mbi.Protect, writableOnly) {
			regions = append(regions, MemoryRegion{
				Base:    uint64(mbi.BaseAddress),
				Size:    uint64(mbi.RegionSize),
				Protect: mbi.Protect,
				Type:    mbi.Type,
			})
		}
		next := mbi.BaseAddress + mbi.RegionSize
		if next <= addr {
			break
		}
		addr = next
	}
	return regions
}

func readMemory(h uintptr, address uint64, buf []byte) (int, error) {
	if len(buf) == 0 {
		return 0, nil
	}
	var read uintptr
	r, _, err := procReadProcessMemory.Call(
		h,
		uintptr(address),
		uintptr(unsafe.Pointer(&buf[0])),
		uintptr(len(buf)),
		uintptr(unsafe.Pointer(&read)),
	)
	if r == 0 && read == 0 {
		return 0, err
	}
	return int(read), nil
}

func writeMemory(h uintptr, address uint64, data []byte) error {
	if len(data) == 0 {
		return nil
	}
	var written uintptr
	r, _, err := procWriteProcessMemory.Call(
		h,
		uintptr(address),
		uintptr(unsafe.Pointer(&data[0])),
		uintptr(len(data)),
		uintptr(unsafe.Pointer(&written)),
	)
	if r == 0 || int(written) != len(data) {
		return fmt.Errorf("写入地址 0x%X 失败：%v", address, err)
	}
	return nil
}
