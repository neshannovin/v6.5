//go:build !windows

// SPDX-License-Identifier: GPL-3.0-or-later
package sharelink

import (
	"os/exec"
	"syscall"
)

func prepareProcess(cmd *exec.Cmd){
	// Aether may spawn Psiphon; own its process group so disconnect tears down
	// both instead of leaving a network-capable orphan outside the tunnel.
	cmd.SysProcAttr=&syscall.SysProcAttr{Setpgid:true}
}
func startNativeProcess(cmd *exec.Cmd) (func(), error) {
	if err:=cmd.Start();err!=nil{return nil,err}
	return func(){},nil
}
func stopProcess(cmd *exec.Cmd){
	_ = syscall.Kill(-cmd.Process.Pid,syscall.SIGKILL)
	_ = cmd.Process.Kill()
}
