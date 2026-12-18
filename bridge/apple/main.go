// A per-run mailbox. No Go pointers escape into Swift.
package main

/*
#include <stdlib.h>
*/
import "C"
import (
	"context"
	"encoding/json"
	"errors"
	"sync"
	"sync/atomic"
	"time"
	"unsafe"

	"github.com/nhosoya/tvia/internal/firetv"
)

type reply struct {
	data []byte
	err  error
}
type request struct {
	id       int
	args     []string
	response chan reply
}
type job struct {
	ctx     context.Context
	cancel  context.CancelFunc
	mu      sync.Mutex
	current *request
	serial  int
	result  []byte
}

var jobs sync.Map
var counter atomic.Uint64

func (j *job) run(parent context.Context, args ...string) ([]byte, error) {
	if err := j.ctx.Err(); err != nil {
		return nil, err
	}
	j.mu.Lock()
	j.serial++
	req := &request{j.serial, args, make(chan reply, 1)}
	j.current = req
	j.mu.Unlock()
	defer func() { j.mu.Lock(); j.current = nil; j.mu.Unlock() }()
	select {
	case r := <-req.response:
		return r.data, r.err
	case <-parent.Done():
		return nil, parent.Err()
	case <-j.ctx.Done():
		return nil, j.ctx.Err()
	}
}

//export FTStart
func FTStart(input *C.char, after *C.char, timeoutMS C.int) C.ulonglong {
	if timeoutMS < 1 || timeoutMS > 30000 || input == nil || after == nil {
		return 0
	}
	raw, level := C.GoString(input), C.GoString(after)
	ctx, cancel := context.WithTimeout(context.Background(), time.Duration(timeoutMS)*time.Millisecond)
	j := &job{ctx: ctx, cancel: cancel}
	id := counter.Add(1)
	jobs.Store(id, j)
	go func() {
		defer cancel()
		var steps []string
		result := firetv.Result{}
		err := json.Unmarshal([]byte(raw), &steps)
		if err == nil {
			plan, e := firetv.Plan(steps, level, 0, 0, 2*time.Second)
			err = e
			if err == nil {
				err = plan.Execute(firetv.NewWithRunner("apple", j.run), result)
			}
		}
		result["ok"] = err == nil
		if err != nil {
			result["error"] = err.Error()
		}
		data, _ := json.Marshal(map[string]any{"result": result})
		j.mu.Lock()
		j.result = data
		j.mu.Unlock()
	}()
	return C.ulonglong(id)
}

//export FTPoll
func FTPoll(id C.ulonglong) *C.char {
	v, ok := jobs.Load(uint64(id))
	if !ok {
		return nil
	}
	j := v.(*job)
	j.mu.Lock()
	defer j.mu.Unlock()
	if j.result != nil {
		return C.CString(string(j.result))
	}
	if r := j.current; r != nil && j.ctx.Err() == nil {
		data, _ := json.Marshal(map[string]any{"id": r.id, "args": r.args})
		return C.CString(string(data))
	}
	return nil
}

//export FTReply
func FTReply(id C.ulonglong, serial C.int, ptr unsafe.Pointer, size C.int) C.int {
	v, ok := jobs.Load(uint64(id))
	if !ok || size > 16<<20 || size > 0 && ptr == nil {
		return 0
	}
	j := v.(*job)
	j.mu.Lock()
	defer j.mu.Unlock()
	r := j.current
	if r == nil || r.id != int(serial) || j.ctx.Err() != nil {
		return 0
	}
	var response reply
	if size < 0 {
		response.err = errors.New("transport failure")
	} else if size > 0 {
		response.data = C.GoBytes(ptr, size)
	}
	j.current = nil
	r.response <- response
	return 1
}

//export FTCancel
func FTCancel(id C.ulonglong) {
	if v, ok := jobs.Load(uint64(id)); ok {
		v.(*job).cancel()
	}
}

//export FTRelease
func FTRelease(id C.ulonglong) {
	if v, ok := jobs.LoadAndDelete(uint64(id)); ok {
		v.(*job).cancel()
	}
}
func main() {}

// FTValidateHTTPS checks a single operation. Both strings are borrowed only
// during this call. No job is created and no transport is invoked.
//
//export FTValidateHTTPS
func FTValidateHTTPS(token, expected *C.char) C.int {
	if token != nil && expected != nil && firetv.ValidateHTTPS(C.GoString(token), C.GoString(expected)) {
		return 1
	}
	return 0
}
