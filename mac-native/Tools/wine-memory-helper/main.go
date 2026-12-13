//go:build windows

package main

import (
	"bytes"
	"encoding/base64"
	"encoding/json"
	"flag"
	"fmt"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

const (
	maxCandidatesKeep   = 3_000_000
	maxUnknownDumpBytes = 512 * 1024 * 1024 // 512 MB 安全上限，避免超大进程 OOM
	maxChunkSize        = 4 * 1024 * 1024
	maxUndoDepth        = 6
)

type FreezeItem struct {
	ID           string    `json:"id"`
	Address      string    `json:"address"`
	ModuleOffset string    `json:"moduleOffset,omitempty"`
	ValueType    ValueType `json:"valueType"`
	Value        string    `json:"value"`
	Hex          bool      `json:"hex,omitempty"`
	resolvedAddr uint64
	encoded      []byte
}

type HelperServer struct {
	mu          sync.RWMutex
	pid         uint32
	procName    string
	procHandle  uintptr
	modules     []ModuleInfo
	scanHistory []*ScanSnapshot
	freezes     []FreezeItem
	token       string
	lastActive  atomic.Int64
	shutdownCh  chan struct{}
	stopOnce    sync.Once
}

func newHelperServer(token string) *HelperServer {
	s := &HelperServer{
		token:      token,
		shutdownCh: make(chan struct{}),
	}
	s.touch()
	go s.freezeLoop()
	return s
}

func (s *HelperServer) touch() {
	s.lastActive.Store(time.Now().Unix())
}

func (s *HelperServer) triggerShutdown() {
	s.stopOnce.Do(func() {
		close(s.shutdownCh)
	})
}

func (s *HelperServer) detachLocked() {
	if s.procHandle != 0 {
		closeHandle(s.procHandle)
		s.procHandle = 0
	}
	s.pid = 0
	s.procName = ""
	s.modules = nil
	s.scanHistory = nil
	s.freezes = nil
}

func (s *HelperServer) freezeLoop() {
	ticker := time.NewTicker(100 * time.Millisecond)
	defer ticker.Stop()
	for {
		select {
		case <-s.shutdownCh:
			return
		case <-ticker.C:
			s.mu.RLock()
			dead := false
			if s.procHandle != 0 && len(s.freezes) > 0 {
				if !isProcessAlive(s.procHandle) {
					dead = true
				} else {
					for _, item := range s.freezes {
						if item.resolvedAddr != 0 && len(item.encoded) > 0 {
							_ = writeMemory(s.procHandle, item.resolvedAddr, item.encoded)
						}
					}
				}
			}
			s.mu.RUnlock()
			if dead {
				s.mu.Lock()
				if s.procHandle != 0 && !isProcessAlive(s.procHandle) {
					s.detachLocked()
				}
				s.mu.Unlock()
			}
		}
	}
}

func (s *HelperServer) authMiddleware(next http.HandlerFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		s.touch()
		auth := r.Header.Get("Authorization")
		if auth != "Bearer "+s.token {
			writeJSON(w, http.StatusUnauthorized, map[string]any{"error": "unauthorized"})
			return
		}
		next(w, r)
	}
}

func writeJSON(w http.ResponseWriter, status int, payload any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(payload)
}

func (s *HelperServer) handleHealth(w http.ResponseWriter, r *http.Request) {
	s.mu.RLock()
	dead := s.procHandle != 0 && !isProcessAlive(s.procHandle)
	s.mu.RUnlock()
	if dead {
		s.mu.Lock()
		if s.procHandle != 0 && !isProcessAlive(s.procHandle) {
			s.detachLocked()
		}
		s.mu.Unlock()
	}
	s.mu.RLock()
	defer s.mu.RUnlock()
	writeJSON(w, http.StatusOK, map[string]any{
		"ok":           true,
		"helperPid":    currentPID(),
		"attachedPid":  s.pid,
		"attachedName": s.procName,
		"frozenCount":  len(s.freezes),
	})
}

func (s *HelperServer) handleProcesses(w http.ResponseWriter, r *http.Request) {
	procs, err := listProcesses()
	if err != nil {
		writeJSON(w, http.StatusInternalServerError, map[string]any{"error": err.Error()})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{"processes": procs})
}

func (s *HelperServer) handleAttach(w http.ResponseWriter, r *http.Request) {
	var req struct {
		PID uint32 `json:"pid"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.PID == 0 {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "无效的进程 PID"})
		return
	}
	h, err := openProcessRW(req.PID)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
		return
	}
	if !isProcessAlive(h) {
		closeHandle(h)
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "目标进程已退出"})
		return
	}
	path := queryProcessPath(h)
	is32 := queryIsWow64(h)
	mods := listModules(req.PID)
	name := ""
	if len(mods) > 0 {
		name = mods[0].Name
	}
	if name == "" && path != "" {
		idx := strings.LastIndexAny(path, `\/`)
		if idx >= 0 {
			name = path[idx+1:]
		} else {
			name = path
		}
	}

	s.mu.Lock()
	s.detachLocked()
	s.pid = req.PID
	s.procName = name
	s.procHandle = h
	s.modules = mods
	s.mu.Unlock()

	writeJSON(w, http.StatusOK, map[string]any{
		"pid":     req.PID,
		"name":    name,
		"path":    path,
		"is32Bit": is32,
		"modules": mods,
	})
}

func (s *HelperServer) handleDetach(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	s.detachLocked()
	s.mu.Unlock()
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *HelperServer) handleModules(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.procHandle == 0 {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "尚未附加到任何进程"})
		return
	}
	s.modules = listModules(s.pid)
	writeJSON(w, http.StatusOK, map[string]any{"modules": s.modules})
}

type scanRequest struct {
	ValueType    ValueType   `json:"valueType"`
	Compare      CompareMode `json:"compare"`
	Value        string      `json:"value"`
	Value2       string      `json:"value2"`
	Hex          bool        `json:"hex"`
	Aligned      bool        `json:"aligned"`
	WritableOnly bool        `json:"writableOnly"`
	MaxResults   int         `json:"maxResults"`
}

type scanResultItem struct {
	Address       string    `json:"address"`
	ModuleOffset  string    `json:"moduleOffset,omitempty"`
	Value         string    `json:"value"`
	PreviousValue string    `json:"previousValue"`
	ValueType     ValueType `json:"valueType"`
}

func (s *HelperServer) handleScanFirst(w http.ResponseWriter, r *http.Request) {
	var req scanRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "请求格式无效"})
		return
	}
	if req.MaxResults <= 0 || req.MaxResults > 1000 {
		req.MaxResults = 200
	}

	s.mu.RLock()
	handle := s.procHandle
	if handle == 0 || !isProcessAlive(handle) {
		s.mu.RUnlock()
		s.mu.Lock()
		if s.procHandle == handle && s.procHandle != 0 {
			s.detachLocked()
		}
		s.mu.Unlock()
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "目标进程未连接或已退出"})
		return
	}
	defer func() {
		if handle != 0 {
			s.mu.RUnlock()
		}
	}()

	started := time.Now()
	regions := enumerateRegions(handle, req.WritableOnly)
	snap := &ScanSnapshot{
		ValueType:    req.ValueType,
		Aligned:      req.Aligned,
		WritableOnly: req.WritableOnly,
		Step:         1,
	}

	if req.Compare == CmpUnknown {
		if !req.ValueType.IsNumeric() {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "文本或字节数组不支持未知初始值扫描"})
			return
		}
		stepSize := 1
		if req.Aligned {
			stepSize = req.ValueType.Alignment()
		}
		var dumped int64
		totalSlots := 0
		for _, reg := range regions {
			if dumped >= maxUnknownDumpBytes {
				break
			}
			for off := uint64(0); off < reg.Size; off += maxChunkSize {
				chunkLen := reg.Size - off
				if chunkLen > maxChunkSize {
					chunkLen = maxChunkSize
				}
				if dumped+int64(chunkLen) > maxUnknownDumpBytes {
					chunkLen = uint64(maxUnknownDumpBytes - dumped)
				}
				buf := make([]byte, chunkLen)
				n, err := readMemory(s.procHandle, reg.Base+off, buf)
				if err != nil || n < req.ValueType.ByteSize() {
					continue
				}
				snap.RegionSnapshots = append(snap.RegionSnapshots, RegionDump{
					Base: reg.Base + off,
					Data: buf[:n],
				})
				dumped += int64(n)
				totalSlots += n / stepSize
			}
		}
		snap.ByteLen = req.ValueType.ByteSize()
		snap.TotalCount = totalSlots
		s.mu.RUnlock()
		committedHandle := handle
		handle = 0
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.procHandle != committedHandle {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "目标进程已切换或退出"})
			return
		}
		s.scanHistory = []*ScanSnapshot{snap}
		writeJSON(w, http.StatusOK, map[string]any{
			"totalCount": snap.TotalCount,
			"step":       snap.Step,
			"canUndo":    false,
			"isUnknown":  true,
			"durationMs": time.Since(started).Milliseconds(),
			"results":    []scanResultItem{},
		})
		return
	}

	var (
		v1, v2  NumericValue
		pattern []byte
		mask    []bool
		err     error
	)
	if req.ValueType.IsNumeric() {
		v1, err = parseNumeric(req.Value, req.ValueType, req.Hex)
		if err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "无效数值：" + err.Error()})
			return
		}
		if req.Compare == CmpBetween {
			v2, err = parseNumeric(req.Value2, req.ValueType, req.Hex)
			if err != nil {
				writeJSON(w, http.StatusBadRequest, map[string]any{"error": "无效区间上限：" + err.Error()})
				return
			}
		}
		snap.ByteLen = req.ValueType.ByteSize()
	} else if req.ValueType == TypeAOB {
		pattern, mask, err = parseAOB(req.Value)
		if err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
			return
		}
		snap.ByteLen = len(pattern)
	} else {
		pattern, err = encodeValue(req.Value, req.ValueType, false)
		if err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
			return
		}
		snap.ByteLen = len(pattern)
	}

	stepSize := 1
	if req.Aligned && req.ValueType.IsNumeric() {
		stepSize = req.ValueType.Alignment()
	}

	var candidates []Candidate
	totalMatched := 0
	buf := make([]byte, maxChunkSize)

	for _, reg := range regions {
		for off := uint64(0); off < reg.Size; off += maxChunkSize {
			chunkLen := reg.Size - off
			if chunkLen > maxChunkSize {
				chunkLen = maxChunkSize
			}
			n, rerr := readMemory(s.procHandle, reg.Base+off, buf[:chunkLen])
			if rerr != nil || n < snap.ByteLen {
				continue
			}
			data := buf[:n]
			base := reg.Base + off

			if req.ValueType.IsNumeric() {
				valSize := snap.ByteLen
				limit := n - valSize
				for i := 0; i <= limit; i += stepSize {
					nv, ok := decodeNumeric(data[i:i+valSize], req.ValueType)
					if !ok {
						continue
					}
					if matchNumericFirst(nv, req.ValueType, req.Compare, v1, v2) {
						totalMatched++
						if len(candidates) < maxCandidatesKeep {
							var c Candidate
							c.Address = base + uint64(i)
							c.Len = uint8(valSize)
							copy(c.Raw[:], data[i:i+valSize])
							candidates = append(candidates, c)
						}
					}
				}
			} else if req.ValueType == TypeAOB {
				patLen := len(pattern)
				limit := n - patLen
				for i := 0; i <= limit; i++ {
					if matchAOB(data[i:i+patLen], pattern, mask) {
						totalMatched++
						if len(candidates) < maxCandidatesKeep {
							var c Candidate
							c.Address = base + uint64(i)
							c.Len = uint8(min(patLen, 8))
							copy(c.Raw[:], data[i:i+int(c.Len)])
							candidates = append(candidates, c)
						}
					}
				}
			} else {
				search := data
				offsetInChunk := 0
				for {
					idx := bytes.Index(search, pattern)
					if idx < 0 {
						break
					}
					totalMatched++
					if len(candidates) < maxCandidatesKeep {
						var c Candidate
						c.Address = base + uint64(offsetInChunk+idx)
						c.Len = uint8(min(len(pattern), 8))
						copy(c.Raw[:], pattern[:c.Len])
						candidates = append(candidates, c)
					}
					advance := idx + 1
					offsetInChunk += advance
					if offsetInChunk+len(pattern) > len(data) {
						break
					}
					search = data[offsetInChunk:]
				}
			}
		}
	}

	snap.Candidates = candidates
	snap.TotalCount = totalMatched
	s.mu.RUnlock()
	committedHandle := handle
	handle = 0
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.procHandle != committedHandle {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "目标进程已切换或退出"})
		return
	}
	s.scanHistory = []*ScanSnapshot{snap}

	items := s.buildResultItemsLocked(snap, req.MaxResults, false)
	writeJSON(w, http.StatusOK, map[string]any{
		"totalCount": snap.TotalCount,
		"step":       snap.Step,
		"canUndo":    false,
		"isUnknown":  false,
		"durationMs": time.Since(started).Milliseconds(),
		"results":    items,
	})
}

func (s *HelperServer) handleScanNext(w http.ResponseWriter, r *http.Request) {
	var req scanRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "请求格式无效"})
		return
	}
	if req.MaxResults <= 0 || req.MaxResults > 1000 {
		req.MaxResults = 200
	}

	s.mu.RLock()
	handle := s.procHandle
	if handle == 0 || !isProcessAlive(handle) {
		s.mu.RUnlock()
		s.mu.Lock()
		if s.procHandle == handle && s.procHandle != 0 {
			s.detachLocked()
		}
		s.mu.Unlock()
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "目标进程未连接或已退出"})
		return
	}
	defer func() {
		if handle != 0 {
			s.mu.RUnlock()
		}
	}()
	if len(s.scanHistory) == 0 {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "请先执行首次扫描"})
		return
	}
	prevSnap := s.scanHistory[len(s.scanHistory)-1]
	vt := prevSnap.ValueType
	if !vt.IsNumeric() {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "文本和字节数组请直接重新执行首次扫描"})
		return
	}

	var v1, v2 NumericValue
	var err error
	switch req.Compare {
	case CmpExact, CmpGreater, CmpLess, CmpIncreasedBy, CmpDecreasedBy:
		v1, err = parseNumeric(req.Value, vt, req.Hex)
		if err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "无效数值：" + err.Error()})
			return
		}
	case CmpBetween:
		v1, err = parseNumeric(req.Value, vt, req.Hex)
		if err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "无效区间下限：" + err.Error()})
			return
		}
		v2, err = parseNumeric(req.Value2, vt, req.Hex)
		if err != nil {
			writeJSON(w, http.StatusBadRequest, map[string]any{"error": "无效区间上限：" + err.Error()})
			return
		}
	}

	started := time.Now()
	valSize := vt.ByteSize()
	var nextCandidates []Candidate
	totalMatched := 0

	if len(prevSnap.RegionSnapshots) > 0 {
		stepSize := 1
		if prevSnap.Aligned {
			stepSize = vt.Alignment()
		}
		for _, dump := range prevSnap.RegionSnapshots {
			curBuf := make([]byte, len(dump.Data))
			n, rerr := readMemory(s.procHandle, dump.Base, curBuf)
			if rerr != nil || n < valSize {
				continue
			}
			limit := min(n, len(dump.Data)) - valSize
			for i := 0; i <= limit; i += stepSize {
				curVal, ok1 := decodeNumeric(curBuf[i:i+valSize], vt)
				prevVal, ok2 := decodeNumeric(dump.Data[i:i+valSize], vt)
				if !ok1 || !ok2 {
					continue
				}
				if matchNumericNext(curVal, prevVal, vt, req.Compare, v1, v2) {
					totalMatched++
					if len(nextCandidates) < maxCandidatesKeep {
						var c Candidate
						c.Address = dump.Base + uint64(i)
						c.Len = uint8(valSize)
						copy(c.Raw[:], curBuf[i:i+valSize])
						nextCandidates = append(nextCandidates, c)
					}
				}
			}
		}
	} else {
		// 按 64KB 窗口合并读取相邻候选地址，减少 ReadProcessMemory 系统调用次数。
		const windowSize = 64 * 1024
		cands := prevSnap.Candidates
		buf := make([]byte, windowSize+valSize)
		for i := 0; i < len(cands); {
			winBase := cands[i].Address
			j := i + 1
			for j < len(cands) && cands[j].Address-winBase < windowSize {
				j++
			}
			span := int((cands[j-1].Address - winBase) + uint64(valSize))
			if span > len(buf) {
				buf = make([]byte, span)
			}
			n, rerr := readMemory(s.procHandle, winBase, buf[:span])
			if rerr == nil && n >= valSize {
				for k := i; k < j; k++ {
					off := int(cands[k].Address - winBase)
					if off+valSize > n {
						continue
					}
					curVal, ok1 := decodeNumeric(buf[off:off+valSize], vt)
					prevVal, ok2 := decodeNumeric(cands[k].Raw[:valSize], vt)
					if !ok1 || !ok2 {
						continue
					}
					if matchNumericNext(curVal, prevVal, vt, req.Compare, v1, v2) {
						totalMatched++
						if len(nextCandidates) < maxCandidatesKeep {
							var c Candidate
							c.Address = cands[k].Address
							c.Len = uint8(valSize)
							copy(c.Raw[:], buf[off:off+valSize])
							nextCandidates = append(nextCandidates, c)
						}
					}
				}
			}
			i = j
		}
	}

	nextSnap := &ScanSnapshot{
		ValueType:    vt,
		Aligned:      prevSnap.Aligned,
		WritableOnly: prevSnap.WritableOnly,
		ByteLen:      valSize,
		Candidates:   nextCandidates,
		Step:         prevSnap.Step + 1,
		TotalCount:   totalMatched,
	}
	s.mu.RUnlock()
	committedHandle := handle
	handle = 0
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.procHandle != committedHandle || len(s.scanHistory) == 0 || s.scanHistory[len(s.scanHistory)-1] != prevSnap {
		writeJSON(w, http.StatusConflict, map[string]any{"error": "扫描状态已变更，请重试"})
		return
	}
	s.scanHistory = append(s.scanHistory, nextSnap)
	if len(s.scanHistory) > maxUndoDepth {
		drop := len(s.scanHistory) - maxUndoDepth
		copy(s.scanHistory, s.scanHistory[drop:])
		for i := len(s.scanHistory) - drop; i < len(s.scanHistory); i++ {
			s.scanHistory[i] = nil
		}
		s.scanHistory = s.scanHistory[:maxUndoDepth]
	}

	items := s.buildResultItemsLocked(nextSnap, req.MaxResults, false)
	writeJSON(w, http.StatusOK, map[string]any{
		"totalCount": nextSnap.TotalCount,
		"step":       nextSnap.Step,
		"canUndo":    len(s.scanHistory) > 1,
		"isUnknown":  false,
		"durationMs": time.Since(started).Milliseconds(),
		"results":    items,
	})
}

func (s *HelperServer) handleScanUndo(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.scanHistory) <= 1 {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "没有可撤销的扫描步骤"})
		return
	}
	s.scanHistory[len(s.scanHistory)-1] = nil
	s.scanHistory = s.scanHistory[:len(s.scanHistory)-1]
	cur := s.scanHistory[len(s.scanHistory)-1]
	items := s.buildResultItemsLocked(cur, 200, true)
	writeJSON(w, http.StatusOK, map[string]any{
		"totalCount": cur.TotalCount,
		"step":       cur.Step,
		"canUndo":    len(s.scanHistory) > 1,
		"isUnknown":  len(cur.RegionSnapshots) > 0,
		"results":    items,
	})
}

func (s *HelperServer) handleScanReset(w http.ResponseWriter, r *http.Request) {
	s.mu.Lock()
	s.scanHistory = nil
	s.mu.Unlock()
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
}

func (s *HelperServer) handleScanResults(w http.ResponseWriter, r *http.Request) {
	s.mu.RLock()
	handle := s.procHandle
	if handle == 0 || !isProcessAlive(handle) {
		s.mu.RUnlock()
		s.mu.Lock()
		if s.procHandle == handle && s.procHandle != 0 {
			s.detachLocked()
		}
		s.mu.Unlock()
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "目标进程未连接或已退出"})
		return
	}
	defer func() {
		if handle != 0 {
			s.mu.RUnlock()
		}
	}()
	if len(s.scanHistory) == 0 {
		writeJSON(w, http.StatusOK, map[string]any{
			"totalCount": 0,
			"step":       0,
			"canUndo":    false,
			"isUnknown":  false,
			"results":    []scanResultItem{},
		})
		return
	}
	cur := s.scanHistory[len(s.scanHistory)-1]
	items := s.buildResultItemsLocked(cur, 200, true)
	writeJSON(w, http.StatusOK, map[string]any{
		"totalCount": cur.TotalCount,
		"step":       cur.Step,
		"canUndo":    len(s.scanHistory) > 1,
		"isUnknown":  len(cur.RegionSnapshots) > 0,
		"results":    items,
	})
}

func (s *HelperServer) buildResultItemsLocked(snap *ScanSnapshot, limit int, refreshLive bool) []scanResultItem {
	if len(snap.Candidates) == 0 {
		return []scanResultItem{}
	}
	count := min(len(snap.Candidates), limit)
	out := make([]scanResultItem, 0, count)
	readLen := snap.ByteLen
	if readLen <= 0 {
		readLen = 4
	}
	if readLen > 64 {
		readLen = 64
	}
	buf := make([]byte, readLen)
	for i := 0; i < count; i++ {
		c := snap.Candidates[i]
		prevStr := formatBytes(c.Raw[:c.Len], snap.ValueType)
		curStr := prevStr
		if refreshLive && s.procHandle != 0 {
			if n, err := readMemory(s.procHandle, c.Address, buf); err == nil && n > 0 {
				curStr = formatBytes(buf[:n], snap.ValueType)
			} else {
				curStr = "??"
			}
		}
		out = append(out, scanResultItem{
			Address:       fmt.Sprintf("0x%X", c.Address),
			ModuleOffset:  formatModuleOffset(c.Address, s.modules),
			Value:         curStr,
			PreviousValue: prevStr,
			ValueType:     snap.ValueType,
		})
	}
	return out
}

func (s *HelperServer) handleMemoryRead(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Items []struct {
			ID           string    `json:"id"`
			Address      string    `json:"address"`
			ModuleOffset string    `json:"moduleOffset"`
			ValueType    ValueType `json:"valueType"`
			Length       int       `json:"length"`
		} `json:"items"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "请求格式无效"})
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.procHandle == 0 || !isProcessAlive(s.procHandle) {
		s.detachLocked()
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "目标进程未连接或已退出"})
		return
	}

	type readResp struct {
		ID           string `json:"id"`
		Address      string `json:"address"`
		ModuleOffset string `json:"moduleOffset,omitempty"`
		Value        string `json:"value"`
		Readable     bool   `json:"readable"`
	}
	results := make([]readResp, 0, len(req.Items))
	for _, it := range req.Items {
		addr, err := resolveAddress(it.Address, it.ModuleOffset, s.modules)
		if err != nil {
			results = append(results, readResp{ID: it.ID, Address: it.Address, Value: "??", Readable: false})
			continue
		}
		size := it.ValueType.ByteSize()
		if size == 0 {
			size = it.Length
			if size <= 0 || size > 128 {
				size = 32
			}
		}
		buf := make([]byte, size)
		n, rerr := readMemory(s.procHandle, addr, buf)
		if rerr != nil || n == 0 {
			results = append(results, readResp{
				ID:           it.ID,
				Address:      fmt.Sprintf("0x%X", addr),
				ModuleOffset: formatModuleOffset(addr, s.modules),
				Value:        "??",
				Readable:     false,
			})
			continue
		}
		results = append(results, readResp{
			ID:           it.ID,
			Address:      fmt.Sprintf("0x%X", addr),
			ModuleOffset: formatModuleOffset(addr, s.modules),
			Value:        formatBytes(buf[:n], it.ValueType),
			Readable:     true,
		})
	}
	writeJSON(w, http.StatusOK, map[string]any{"items": results})
}

func (s *HelperServer) handleMemoryWrite(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Items []struct {
			Address      string    `json:"address"`
			ModuleOffset string    `json:"moduleOffset"`
			ValueType    ValueType `json:"valueType"`
			Value        string    `json:"value"`
			Hex          bool      `json:"hex"`
		} `json:"items"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "请求格式无效"})
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.procHandle == 0 || !isProcessAlive(s.procHandle) {
		s.detachLocked()
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "目标进程未连接或已退出"})
		return
	}

	written := 0
	var failures []string
	for _, it := range req.Items {
		addr, err := resolveAddress(it.Address, it.ModuleOffset, s.modules)
		if err != nil {
			failures = append(failures, err.Error())
			continue
		}
		data, err := encodeValue(it.Value, it.ValueType, it.Hex)
		if err != nil {
			failures = append(failures, err.Error())
			continue
		}
		if err := writeMemory(s.procHandle, addr, data); err != nil {
			failures = append(failures, err.Error())
			continue
		}
		written++
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"written":  written,
		"failures": failures,
	})
}

func (s *HelperServer) handleMemoryDump(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Address      string `json:"address"`
		ModuleOffset string `json:"moduleOffset"`
		Size         int    `json:"size"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "请求格式无效"})
		return
	}
	if req.Size <= 0 || req.Size > 1024 {
		req.Size = 256
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.procHandle == 0 || !isProcessAlive(s.procHandle) {
		s.detachLocked()
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "目标进程未连接或已退出"})
		return
	}
	addr, err := resolveAddress(req.Address, req.ModuleOffset, s.modules)
	if err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": err.Error()})
		return
	}
	buf := make([]byte, req.Size)
	n, rerr := readMemory(s.procHandle, addr, buf)
	if rerr != nil || n == 0 {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "无法读取该地址附近的内存"})
		return
	}
	writeJSON(w, http.StatusOK, map[string]any{
		"address": fmt.Sprintf("0x%X", addr),
		"size":    n,
		"data":    base64.StdEncoding.EncodeToString(buf[:n]),
	})
}

func (s *HelperServer) handleFreezeSync(w http.ResponseWriter, r *http.Request) {
	var req struct {
		Items []FreezeItem `json:"items"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeJSON(w, http.StatusBadRequest, map[string]any{"error": "请求格式无效"})
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.procHandle == 0 || !isProcessAlive(s.procHandle) {
		s.freezes = nil
		writeJSON(w, http.StatusOK, map[string]any{"frozenCount": 0})
		return
	}
	var valid []FreezeItem
	for _, it := range req.Items {
		addr, err := resolveAddress(it.Address, it.ModuleOffset, s.modules)
		if err != nil {
			continue
		}
		data, err := encodeValue(it.Value, it.ValueType, it.Hex)
		if err != nil {
			continue
		}
		it.resolvedAddr = addr
		it.encoded = data
		valid = append(valid, it)
	}
	s.freezes = valid
	writeJSON(w, http.StatusOK, map[string]any{"frozenCount": len(valid)})
}

func (s *HelperServer) handleShutdown(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{"ok": true})
	go func() {
		time.Sleep(50 * time.Millisecond)
		s.triggerShutdown()
	}()
}

func main() {
	port := flag.Int("port", 0, "TCP listen port on 127.0.0.1 (0 for random)")
	tokenFile := flag.String("token-file", "", "Path to file containing bearer token")
	readyFile := flag.String("ready-file", "", "Path to write ready JSON with bound port")
	idleTimeout := flag.Int("idle-timeout", 45, "Auto-exit after N seconds of inactivity")
	flag.Parse()

	if *tokenFile == "" {
		os.Exit(2)
	}
	rawToken, err := os.ReadFile(*tokenFile)
	if err != nil {
		os.Exit(2)
	}
	token := strings.TrimSpace(string(rawToken))
	if len(token) < 16 {
		os.Exit(2)
	}

	ln, err := net.Listen("tcp", fmt.Sprintf("127.0.0.1:%d", *port))
	if err != nil {
		os.Exit(3)
	}
	boundPort := ln.Addr().(*net.TCPAddr).Port

	srv := newHelperServer(token)
	mux := http.NewServeMux()
	mux.HandleFunc("GET /health", srv.authMiddleware(srv.handleHealth))
	mux.HandleFunc("GET /processes", srv.authMiddleware(srv.handleProcesses))
	mux.HandleFunc("POST /attach", srv.authMiddleware(srv.handleAttach))
	mux.HandleFunc("POST /detach", srv.authMiddleware(srv.handleDetach))
	mux.HandleFunc("GET /modules", srv.authMiddleware(srv.handleModules))
	mux.HandleFunc("POST /scan/first", srv.authMiddleware(srv.handleScanFirst))
	mux.HandleFunc("POST /scan/next", srv.authMiddleware(srv.handleScanNext))
	mux.HandleFunc("POST /scan/undo", srv.authMiddleware(srv.handleScanUndo))
	mux.HandleFunc("POST /scan/reset", srv.authMiddleware(srv.handleScanReset))
	mux.HandleFunc("GET /scan/results", srv.authMiddleware(srv.handleScanResults))
	mux.HandleFunc("POST /memory/read", srv.authMiddleware(srv.handleMemoryRead))
	mux.HandleFunc("POST /memory/write", srv.authMiddleware(srv.handleMemoryWrite))
	mux.HandleFunc("POST /memory/dump", srv.authMiddleware(srv.handleMemoryDump))
	mux.HandleFunc("POST /freeze/sync", srv.authMiddleware(srv.handleFreezeSync))
	mux.HandleFunc("POST /shutdown", srv.authMiddleware(srv.handleShutdown))

	httpServer := &http.Server{Handler: mux}

	if *readyFile != "" {
		payload, _ := json.Marshal(map[string]any{
			"port": boundPort,
			"pid":  currentPID(),
		})
		tmp := *readyFile + ".tmp"
		_ = os.WriteFile(tmp, payload, 0600)
		_ = os.Rename(tmp, *readyFile)
	}

	// 空闲看门狗：宿主退出或长时间无心跳自动关闭，避免 Wine 容器内残留后台进程。
	if *idleTimeout > 0 {
		go func() {
			ticker := time.NewTicker(3 * time.Second)
			defer ticker.Stop()
			for {
				select {
				case <-srv.shutdownCh:
					return
				case <-ticker.C:
					if time.Now().Unix()-srv.lastActive.Load() > int64(*idleTimeout) {
						srv.triggerShutdown()
						return
					}
				}
			}
		}()
	}

	go func() {
		<-srv.shutdownCh
		srv.mu.Lock()
		srv.detachLocked()
		srv.mu.Unlock()
		_ = httpServer.Close()
	}()

	_ = httpServer.Serve(ln)
}
