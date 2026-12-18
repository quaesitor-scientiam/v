import os
import time
import flag
import strconv
import sync.stdatomic

// for SIGTSTP and SIGCONT, which differ between Unix systems
#include <signal.h>

struct Context {
mut:
	timeout  f64
	cmd_args []string
}

// term_pause is how long a command has between its SIGTERM, or on Windows a Ctrl-C or Ctrl-Break
// at the console, and the kill of everything it started. A command that is itself a `v timeout`
// passes the signal on in that time.
const term_pause = 50 * time.millisecond

// received_signal is the signal that note_signal was called with, or 0.
const received_signal = stdatomic.new_atomic(i64(0))

// stop_requested is 1 when note_stop was called, else 0.
const stop_requested = stdatomic.new_atomic(i64(0))

// tool_pid is the pid of `v timeout` itself.
const tool_pid = os.getpid()

// sigbreak is what Ctrl-Break sends on Windows.
const sigbreak = unsafe { os.Signal(21) }

// status_control_c_exit is the exit code of a program that Ctrl-C or Ctrl-Break ended on Windows.
const status_control_c_exit = -1073741510

// command is the command that runs under the limit. It is a constant, so that
// exit_on_failed_start can see it; main is the only one that changes it.
const command = os.new_process('')

// note_signal notes a signal for the main loop. A forked child has this handler too, until it
// executes the command. There it ends the child: a signal that is only noted would be lost with
// the child's copy of received_signal, and the command would start after all.
fn note_signal(sig os.Signal) {
	$if !windows {
		if os.getpid() != tool_pid {
			C._exit(128 + int(sig))
		}
	}
	received_signal.store(i64(sig))
}

// note_stop notes a SIGTSTP for the main loop. It does nothing else: a forked child that still has
// this handler must go on to execute the command.
fn note_stop(_ os.Signal) {
	stop_requested.store(1)
}

// note_signals keeps the signals that would end this process for the main loop, and on Unix
// SIGTSTP. On Windows those are Ctrl-C and Ctrl-Break.
fn note_signals() {
	signals := $if windows { [os.Signal.int, sigbreak] } $else { [os.Signal.hup, .int, .quit, .term] }
	for sig in signals {
		catch(sig, note_signal)
	}
	$if !windows {
		// unsafe: the system's own number; os.Signal.tstp is 20 everywhere but on macOS
		catch(unsafe { os.Signal(C.SIGTSTP) }, note_stop)
	}
}

// catch has `handler` called for `sig`. A signal that is ignored already, as SIGHUP is under
// `nohup`, stays ignored, here and in the command.
fn catch(sig os.Signal, handler os.SignalHandler) {
	previous := os.signal_opt(sig, handler) or { return }
	if voidptr(previous) == voidptr(1) { // SIG_IGN
		os.signal_opt(sig, previous) or {}
	}
}

// pass_on sends `sig` to the process group of the command. The command must not have been
// waited for yet: after that its pid can belong to another process.
// On Unix a command that ignores `sig` goes on, also when this process has ended.
// On Windows Ctrl-C is switched off in a new process group, so the command gets a Ctrl-Break for
// it; a Ctrl-Break at the console has reached it already. It gets time to act on that: what still
// runs when this process ends is killed with the job. A Ctrl-Break that was sent to the group of this
// process only, as an outer `v timeout` does at Ctrl-C, looks the same here but has not reached the
// command, which then ends without acting on it.
fn pass_on(p &os.Process, sig i64) {
	$if windows {
		if sig != i64(sigbreak) {
			C.GenerateConsoleCtrlEvent(C.CTRL_BREAK_EVENT, u32(p.pid))
		}
		time.sleep(term_pause)
	} $else {
		signal_group(p, int(sig))
	}
}

// signal_group sends `sig` to the process group of the command, or to the command when the group is
// not there yet: the command has only just been forked then.
fn signal_group(p &os.Process, sig int) {
	$if !windows {
		if C.kill(-p.pid, sig) != 0 {
			C.kill(p.pid, sig)
		}
	}
}

// stop_with stops the process group of the command and then this process, as Ctrl-Z stops a job,
// and continues the group when this process is continued. The command must not have been waited
// for yet.
fn stop_with(p &os.Process) {
	$if !windows {
		signal_group(p, C.SIGTSTP)
		// unsafe: the system's own number, as in note_signals, and SIG_DFL
		os.signal_opt(unsafe { os.Signal(C.SIGTSTP) }, unsafe { os.SignalHandler(voidptr(0)) }) or {} // SIG_DFL
		C.kill(os.getpid(), C.SIGTSTP)
		catch(unsafe { os.Signal(C.SIGTSTP) }, note_stop)
		signal_group(p, C.SIGCONT)
	}
}

// end_by_signal ends this process by `sig` itself, not with an exit code, so that a waiting
// shell sees what it would have seen without the handler: a script stops at Ctrl-C.
@[noreturn]
fn end_by_signal(sig i64) {
	$if windows {
		exit(status_control_c_exit)
	} $else {
		os.signal_opt(unsafe { os.Signal(sig) }, unsafe { os.SignalHandler(voidptr(0)) }) or {} // SIG_DFL
		C.kill(os.getpid(), sig)
	}
	exit(128 + int(sig))
}

// end_command ends the command, and when it has a process group of its own, everything that it
// started. It must not ask whether the command has ended before the group is killed: asking
// collects an ended command, and signal_pgkill does nothing after that.
fn end_command(mut p os.Process) {
	$if !windows {
		p.signal_term()
		time.sleep(term_pause)
	}
	if p.use_pgroup {
		p.signal_pgkill()
	}
	p.signal_kill()
	p.wait()
}

// failed_start_code returns the exit code for a command that cannot be started, the same as
// `timeout` in coreutils: 126 when there is something with that name, and 127 when there is not.
fn failed_start_code(name string) int {
	if name == '' {
		return 127
	}
	mut paths := [name]
	in_path := !name.contains(os.path_separator)
	if in_path {
		$if !windows {
			paths.clear() // a shell does not look in the current folder either
		}
		for folder in os.getenv('PATH').split(os.path_delimiter) {
			paths << os.join_path_single(folder, name)
		}
	}
	for path in paths {
		if _ := os.stat(path) {
			return 126
		} else {
			// Any other error, like that of a folder that may not be searched, is no proof that
			// nothing is there. In PATH a file in the place of a folder is passed over.
			if err.code() != C.ENOENT && !(in_path && err.code() == C.ENOTDIR) {
				return 126
			}
		}
	}
	return 127
}

// can_be_executed reports whether `name` is a file that may be executed, or stands for one in
// PATH. Whether the system then takes it for a program shows only when it is started.
fn can_be_executed(name string) bool {
	path := os.find_abs_path_of_executable(name) or { return false }
	return os.is_file(path) && os.is_executable(path)
}

// exit_on_failed_start replaces the exit code 1 of os.Process.run, which on Windows ends this
// process itself when the command cannot be started, after it has printed the reason.
fn exit_on_failed_start() {
	if command.status == .not_started {
		C._exit(failed_start_code(command.filename))
	}
}

fn main() {
	mut fp := flag.new_flag_parser(os.args[1..])
	fp.application('v timeout')
	fp.version('0.0.2')
	fp.description('Run a command with a time limit. When it passes, the command and everything it started (on Unix: everything in its process group) are ended, and the exit code is 124. It is 127 when the command is not found, and 126 when it is not executable. Example: `v timeout 0.3 v run examples/hello_world.v`')
	fp.arguments_description('timeout_in_seconds CMD [ARGS]')
	fp.limit_free_args_to_at_least(2)!

	foreground := fp.bool('foreground', 0, false, 'Keep CMD in the foreground: on Unix it can read from the terminal and change its settings then, on Windows it gets Ctrl-C itself. Only CMD itself is ended then, not what it started. It has to be the first argument.')
	if fp.bool('help', `h`, false, 'Show this help screen.') {
		println(fp.usage())
		exit(0)
	}

	args := fp.finalize() or {
		eprintln('Argument error: ${err}')
		exit(125) // mimic the exit codes of `timeout` in coreutils
	}
	// The parser also takes options from behind the limit. There this one can be meant for CMD, so it is
	// taken as the first argument only, and refused in any other place before a `--`.
	for i, arg in os.args#[1..] {
		if arg == '--' {
			break
		}
		if i > 0 && (arg == '--foreground' || arg.starts_with('--foreground=')) {
			eprintln('Argument error: `${arg}` has to be the first argument. Put `--` before CMD to pass it to CMD.')
			exit(125)
		}
	}

	ctx := Context{
		timeout:  strconv.atof64(args[0]) or {
			eprintln('Invalid timeout: ${args[0]}')
			exit(125)
		}
		cmd_args: args[1..].clone()
	}

	mut cmd := ctx.cmd_args[0]
	if !os.exists(cmd) {
		cmd = os.find_abs_path_of_executable(cmd) or { cmd }
	}

	$if windows {
		at_exit(exit_on_failed_start) or {}
	} $else {
		// Here a failed start looks like a command that ends with exit code 1.
		if !can_be_executed(ctx.cmd_args[0]) {
			eprintln('Cannot execute: ${ctx.cmd_args.join(' ')}')
			exit(failed_start_code(ctx.cmd_args[0]))
		}
	}

	mut p := unsafe { command } // set up and run only here
	p.filename = cmd
	p.set_args(ctx.cmd_args[1..])
	// A group of its own on Unix, a job on Windows, so that the command can be ended together
	// with everything it started.
	p.use_pgroup = !foreground
	if p.use_pgroup {
		note_signals()
	}
	p.run()

	limit := i64(ctx.timeout * time.second)
	started := time.new_stopwatch()
	for p.is_alive() {
		sig := received_signal.load()
		if sig != 0 {
			pass_on(p, sig)
			end_by_signal(sig)
		}
		if stop_requested.load() != 0 {
			stop_requested.store(0)
			stop_with(p)
		}
		if i64(started.elapsed()) >= limit {
			end_command(mut p)
			exit(124) // timeout
		}
		time.sleep(time.millisecond)
	}
	p.wait()
	sig := received_signal.load()
	if sig != 0 {
		end_by_signal(sig) // it came while the command was ending by itself
	}
	exit(p.code)
}
