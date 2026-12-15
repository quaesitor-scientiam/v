module fastc

import os
import v.cmdexec
import v.flat
import v.pref

const generic_call_scope_prelude = 'module main

struct Foo {
	num int
}

const c = 2

fn ident[T](x T) T {
	return x
}

fn word() string {
	return "w"
}
'

// A single-file build refuses a generic nothing calls, so this one is apart.
const generic_call_scope_pair = '
fn both[A, B](a A, b B) string {
	return "\${a}\${b}"
}
'

// generic_call_scope_types returns the types the call scan gives the generic calls of `body`, in
// source order, with `?` at the end when it left one unresolved.
fn generic_call_scope_types(body string) string {
	prefs := pref.new_preferences()
	source := generic_call_scope_prelude + generic_call_scope_pair + body
	mut by_name := map[string]FastcGenericFn{}
	for generic in fastc_scan_generic_fns(source, 'scope.v', prefs, 0) {
		by_name[generic.name] = generic
	}
	assert by_name.len == 2
	scan := fastc_scan_generic_calls_of_file([
		FastcSourceFile{
			path:   'scope.v'
			source: source
		},
	], prefs, 0, by_name)
	if scan.error_message != '' {
		return scan.error_message
	}
	mut types := scan.calls.map(flat.source_type_name(it.concrete))
	if scan.unresolvable.len > 0 {
		types << '?'
	}
	return types.join(' ')
}

fn test_fastc_generic_call_does_not_use_the_type_of_a_local_from_a_closed_block() {
	for body, expected in {
		// The second `z` has a type the scan reads.
		'if true { z := 3; ident(z) }\nif true { z := "w"; ident(z) }':                                        'int string'
		'if true { z := Foo{num: 2}; ident(z) }\nif true { z := "w"; ident(z) }':                              'Foo string'
		'for z := 0; z < 1; z++ { ident(z) }\nfor z := "a"; z == ""; { ident(z) }':                            'int string'
		'if true { if true { z := 3; ident(z) }\nz := "w"; ident(z) }':                                        'int string'
		// The second `z`, or the constant `c`, has one it does not read.
		'if true { z := 3; ident(z) }\nz := word()\nident(z)':                                                 'int ?'
		'if true { z := Foo{num: 2}; ident(z) }\nz := word()\nident(z)':                                       'Foo ?'
		'if true { z := 3; ident(z) }\nfor z in ["q"] { ident(z) }':                                           'int ?'
		'for z := 0; z < 1; z++ { ident(z) }\nz := word()\nident(z)':                                          'int ?'
		'if true { c := "in"; ident(c) }\nident(c)':                                                           'string ?'
		// More than one way to end a loop header, and a function literal's blocks.
		'for z := Foo{num: 0}; z.num < 1; { ident(z)\nbreak }\nz := word()\nident(z)':                         'Foo ?'
		'for z := 0; z < 1; z = next(z) or { break } { ident(z) }\nz := word()\nident(z)':                     'int ?'
		'for z := 0; z < 2; z += fn () int { return 1 }() { ident(z) }\nz := word()\nident(z)':                'int ?'
		'for z := 0; z < 2; z += Foo{num: 1}.num { ident(z) }\nz := word()\nident(z)':                         'int ?'
		'for z := 0; z < 1; z++ { ident(z) } z := word()\nident(z)':                                           'int ?'
		'for z := 0; z < 1; z++ { ident(z) }\n*p = 1\nz := word()\nident(z)':                                  'int ?'
		'for z := 0; z < 1; z++ { ident(z) }\n(word()).len\nz := word()\nident(z)':                            'int ?'
		'for z := 0; z < 2; z += f(Foo{num: 1}) { ident(z) }\nz := word()\nident(z)':                          'int ?'
		'for z := 0; z < 2; z += g(Foo{num: 1}, 2) { ident(z) }\nz := word()\nident(z)':                       'int ?'
		'for z := 0; z < 2; z += [Foo{num: 1}][0].num { ident(z) }\nz := word()\nident(z)':                    'int ?'
		'for z := 0; z < 2; z += {"a": 1}["a"] { ident(z) }\nz := word()\nident(z)':                           'int ?'
		'for z := 0; z < 2; z += h() or { 0 } + 1 { ident(z) }\nz := word()\nident(z)':                        'int ?'
		'for y, z := 0, 1; y < 1; y++ { ident(z) }\nz := word()\nident(z)':                                    'int ?'
		'for z := 0; z < fn () int { a := 1; return a }(); z++ { ident(z) }\nz := word()\nident(z)':           'int ?'
		'f := fn () { if true { z := 3; ident(z) }\nz := word()\nident(z) }\nf()\nident(1)':                   'int int ?'
		'if yes() or { z := 3; ident(z) == 3 } { z := word()\nident(z) }':                                     'int ?'
		'if yes() or { z := 3; ident(z); for y in xs { }\nw()\nh() or { 0 } == 1 } { z := word()\nident(z) }': 'int ?'
	} {
		assert generic_call_scope_types('fn main() {\n${body}\n}\n') == expected, body
	}
}

fn test_fastc_generic_call_keeps_the_type_of_a_local_whose_block_is_open() {
	for body, expected in {
		'z := 3\nif true { y := "y"; ident(y) }\nident(z)':                                'string int'
		'z := Foo{num: 2}\nident(z)\nif true { ident(z) }\nident(z)':                      'Foo Foo Foo'
		'z := 3\ns := "\${z}"\nident(z)':                                                  'int'
		'z := 3\nm := {"a": 1}\nident(z)':                                                 'int'
		'for z := 0; z < 1; z++ { if z == 0 { println("in") }\nident(z) }':                'int'
		'for z := 0; z < Foo{num: 1}.num; z++ { ident(z) }':                               'int'
		'for z := Foo{num: 0}; z.num < 1; { ident(z)\nbreak }\nident(true)':               'Foo bool'
		'for z := 0; z < 1; z = next(z) or { break } { ident(z) }\nident(true)':           'int bool'
		'for y, z := 0, 1; y < 1; y++ { ident(z) }\nident(true)':                          'int bool'
		'z := 3\nf := fn () string { z := "in"; return ident(z) }\nf()\nident(z)':         'string int'
		'z := 3\nf := fn () { if true { z := "in"; ident(z) } }\nf()\nident(z)':           'string int'
		'z := 3\nif true { y := "y"; both(z, y) }\nboth(z, z)':                            'int,string int,int'
		'for x in xs { z := x }\nz := "a"\nif true { }\nident(z)':                         'string'
		'for z := 0; z < 1; z++ { ident(z) } }\nfn show(z string) { if true { } ident(z)': 'int string'
	} {
		assert generic_call_scope_types('fn main() {\n${body}\n}\n') == expected, body
	}
	assert generic_call_scope_types('fn show(z int) {\nif true { y := "y"; ident(y) }\nident(z)\n}\n') == 'string int'
}

const generic_call_scope_readable = '
fn main() {
	if true {
		z := 3
		println(ident(z))
	}
	if true {
		z := "w"
		println(ident(z))
	}
	for z := 0; z < 1; z++ {
		println(ident(z))
	}
	z := true
	println(ident(z))
	println(both(1, "x"))
}
'

// A single-file build has no fallback for an unresolved type parameter: with a wrong type it
// printed an address where V prints `w`, or crashed, so it has to refuse the program.
fn test_fastc_single_file_build_never_runs_a_generic_call_with_a_closed_blocks_type() {
	$if !macos && !linux {
		return
	}
	root := os.join_path(os.vtmp_dir(), 'fastc_generic_call_scope_${os.getpid()}')
	os.mkdir_all(root) or { panic(err) }
	defer {
		os.rmdir_all(root) or {}
	}
	env := {
		'VFLAGS':  ''
		'VOSARGS': ''
	}
	source := os.join_path(root, 'scope.v')
	program := os.join_path(root, 'program')
	os.write_file(source, generic_call_scope_prelude + generic_call_scope_pair + generic_call_scope_readable) or { panic(err) }
	build := cmdexec.run_in_merged_with_env(@VEXE, ['-b', 'fastc', '-gc', 'none', '-o', program,
		source], '', env)
	assert build.exit_code == 0, build.output
	run := cmdexec.run(program, [])
	assert run.exit_code == 0, run.output
	assert run.output.trim_space().split_into_lines() == ['3', 'w', '0', 'true', '1x'], run.output
	for body in ['if true { z := 3; println(ident(z)) }\nz := word()\nprintln(ident(z))',
		'for z := 0; z < 1; z++ { println(ident(z)) }\nz := word()\nprintln(ident(z))',
		'if true { c := "in"; println(ident(c)) }\nprintln(ident(c))'] {
		refused := os.join_path(root, 'refused.v')
		os.write_file(refused, '${generic_call_scope_prelude}\nfn main() {\n${body}\n}\n') or {
			panic(err)
		}
		result := cmdexec.run_in_merged_with_env(@VEXE, ['-b', 'fastc', '-gc', 'none', '-o',
			os.join_path(root, 'refused'), refused], '', env)
		assert result.exit_code != 0, body
		assert result.output.contains('undeclared type `T`'), result.output
	}
}
