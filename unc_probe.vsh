// What does this Windows say about a device prefix with no drive, share or volume after it?
// Run: <compiler> run unc_probe.vsh, with a V that has vlang/v#34774. An older one resolves the
// prefix away and makes `UNC`, `stray` and `GLOBALROOT` in the current folder and on its drive.
//
// trace: for path `\\?\UNC`: exists() calls GetFileAttributesW -> on this machine expected
//   INVALID (false); is_dir false; os.mkdir -> CreateDirectoryW error code N; os.mkdir_all ->
//   exists false -> split_network_root gives root `\\?\UNC`, rest `` -> one empty part ->
//   mkdir(`\\?\UNC\`) -> error. Each row prints: path, exists, is_dir, mkdir result, exists again, rmdir result
//   (only after a mkdir that worked), mkdir_all result.
// controls: must pass (made): a fresh folder `\\?\<tmp>\unc_probe_ok_<pid>` as a row ->
//   exists=false mkdir=OK then exists=true rmdir=OK mkdir_all=OK.
//   must fail: `\\?\<tmp>\unc_probe_missing_<pid>\a` with os.mkdir -> error 3 (parent missing).
import os

fn try(make fn (string) !, p string) string {
	make(p) or { return 'err ${err.code()}' }
	return 'OK'
}

fn row(p string) {
	e := os.exists(p)
	d := os.is_dir(p)
	m := try(fn (p string) ! {
		os.mkdir(p)!
	}, p)
	// A mkdir that worked is undone, so that mkdir_all is asked about the same state as mkdir was.
	e2 := os.exists(p)
	r := if m == 'OK' {
		try(fn (p string) ! {
			os.rmdir(p)!
		}, p)
	} else {
		'-'
	}
	a := try(fn (p string) ! {
		os.mkdir_all(p)!
	}, p)
	println('${p:-40} exists=${e:-5} is_dir=${d:-5} mkdir=${m:-9} then exists=${e2:-5} rmdir=${r:-9} mkdir_all=${a}')
}

tmp := os.real_path(os.vtmp_dir())
ok := '\\\\?\\${tmp}\\unc_probe_ok_${os.getpid()}'
missing := '\\\\?\\${tmp}\\unc_probe_missing_${os.getpid()}\\a'
println('--- controls')
print('control pass: ')
row(ok)
os.rmdir(ok) or {}
println('control fail: mkdir=${try(fn (p string) ! {
	os.mkdir(p)!
}, missing)}')
println('--- rows')
for p in ['\\\\?\\UNC', '\\\\?\\UNC\\', '\\\\?\\unc', '\\\\.\\UNC', '\\\\.\\UNC\\', '\\\\?\\',
	'\\\\.\\', '\\\\?\\stray', '\\\\?\\UNC\\127.0.0.1', '\\\\.\\UNC\\127.0.0.1',
	'\\\\?\\UNC\\127.0.0.1\\v_no_share_probe\\a', '\\\\.\\stray', '//?/stray', '\\\\?\\stray\\a',
	'\\\\?\\GLOBALROOT', '\\\\?\\C:', '\\\\?\\C:\\'] {
	row(p)
}
println(os.execute('cmd /c ver').output.trim_space())
