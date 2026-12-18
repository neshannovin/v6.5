//go:build windows

// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"context"
	"os/exec"
	"strconv"
	"sync"
	"syscall"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

func prepareProcess(cmd *exec.Cmd) {
	// HideWindow alone does not prevent creation of a new console for CLI EXEs.
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow:true, CreationFlags:windows.CREATE_NO_WINDOW}
}

func startNativeProcess(cmd *exec.Cmd) (func(), error) {
	job,err:=windows.CreateJobObject(nil,nil)
	if err!=nil{return nil,err}
	var once sync.Once
	release:=func(){once.Do(func(){_ = windows.CloseHandle(job)})}
	info:=windows.JOBOBJECT_EXTENDED_LIMIT_INFORMATION{}
	info.BasicLimitInformation.LimitFlags=windows.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
	if _,err=windows.SetInformationJobObject(job,windows.JobObjectExtendedLimitInformation,uintptr(unsafe.Pointer(&info)),uint32(unsafe.Sizeof(info)));err!=nil{
		release();return nil,err
	}
	if err=cmd.Start();err!=nil{release();return nil,err}
	process,err:=windows.OpenProcess(windows.PROCESS_SET_QUOTA|windows.PROCESS_TERMINATE,false,uint32(cmd.Process.Pid))
	if err==nil{
		err=windows.AssignProcessToJobObject(job,process)
		_ = windows.CloseHandle(process)
	}
	if err!=nil{
		// Refuse to leave an unmanaged network-capable child running.
		stopUnmanagedProcess(cmd);_ = cmd.Wait();release();return nil,err
	}
	// This handle is non-inheritable. Windows closes it if sohrabi-core is
	// killed, tearing down Aether AND its external Psiphon child automatically.
	return release,nil
}

func stopProcess(cmd *exec.Cmd) {
	// Kill uses the process handle, not a possibly recycled PID. Wait then
	// closes the job, which kills any surviving Psiphon children.
	if cmd.Process!=nil{_ = cmd.Process.Kill()}
}

func stopUnmanagedProcess(cmd *exec.Cmd) {
	if cmd.Process==nil{return}
	ctx,cancel:=context.WithTimeout(context.Background(),3*time.Second);defer cancel()
	kill:=exec.CommandContext(ctx,"taskkill.exe","/PID",strconv.Itoa(cmd.Process.Pid),"/T","/F")
	kill.SysProcAttr=&syscall.SysProcAttr{HideWindow:true,CreationFlags:windows.CREATE_NO_WINDOW}
	_ = kill.Run()
	_ = cmd.Process.Kill()
}
