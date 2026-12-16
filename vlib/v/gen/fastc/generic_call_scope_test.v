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
	return generic_call_types([generic_call_scope_prelude + generic_call_scope_pair + body], 2)
}

// generic_call_types is generic_call_scope_types for the last of `sources`, which together declare
// `generics` generic functions.
fn generic_call_types(sources []string, generics int) string {
	prefs := pref.new_preferences()
	mut by_name := map[string]FastcGenericFn{}
	mut files := []FastcSourceFile{}
	for i, source in sources {
		for generic in fastc_scan_generic_fns(source, 'scope.v', prefs, i) {
			by_name[generic.name] = generic
		}
		files << FastcSourceFile{
			path:   'scope.v'
			source: source
		}
	}
	assert by_name.len == generics
	scan := fastc_scan_generic_calls_of_file(files, prefs, files.len - 1, by_name)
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
		'if true { z := 3; ident(z) }\nif true { z := "w"; ident(z) }':                                                  'int string'
		'if true { z := Foo{num: 2}; ident(z) }\nif true { z := "w"; ident(z) }':                                        'Foo string'
		'for z := 0; z < 1; z++ { ident(z) }\nfor z := "a"; z == ""; { ident(z) }':                                      'int string'
		'if true { if true { z := 3; ident(z) }\nz := "w"; ident(z) }':                                                  'int string'
		// The second `z`, or the constant `c`, has one it does not read.
		'if true { z := 3; ident(z) }\nz := word()\nident(z)':                                                           'int ?'
		'if true { z := Foo{num: 2}; ident(z) }\nz := word()\nident(z)':                                                 'Foo ?'
		'if true { z := 3; ident(z) }\nfor z in ["q"] { ident(z) }':                                                     'int ?'
		'for z := 0; z < 1; z++ { ident(z) }\nz := word()\nident(z)':                                                    'int ?'
		'if true { c := "in"; ident(c) }\nident(c)':                                                                     'string ?'
		// A header that spans lines, where the scanner adds a `;` to some line ends.
		'for z := 0; z < next(\n1\n); z++ { ident(z) }\nz := word()\nident(z)':                                          'int ?'
		'for z := 0; z < next(1 // one\n); z++ { ident(z) }\nz := word()\nident(z)':                                     'int ?'
		'for z := next(\n1\n); z < 3; z++ { ident(z) }\nz := word()\nident(z)':                                          '?'
		'for z := 0; (\nz < 2\n); z++ { ident(z) }\nz := word()\nident(z)':                                              'int ?'
		'for z := 0; z < [\n2,\n3\n][0]; z++ { ident(z) }\nz := word()\nident(z)':                                       'int ?'
		'for z := 0; z < 2; z += next(\n1\n) { ident(z) }\nz := word()\nident(z)':                                       'int ?'
		'for z := 0; z < Foo{\nnum: 2\n}.num; z++ { ident(z) }\nz := word()\nident(z)':                                  'int ?'
		'for z := 0; z < foo\n.num; z++ { ident(z) }\nz := word()\nident(z)':                                            'int ?'
		'for z := 0; z < 2\n&& z < 5; z++ { ident(z) }\nz := word()\nident(z)':                                          'int ?'
		'for z := 0; z < 1\n\t+ 1; z++ { ident(z) }\nz := word()\nident(z)':                                             'int ?'
		'for z := 0; z < 3\n\t- 1; z++ { ident(z) }\nz := word()\nident(z)':                                             'int ?'
		'for z := 0; -2 < -z; z++ { ident(z) }\nif yes() { z := word()\nident(z) }':                                     'int ?'
		'for z := 0; z < 2; z = next(z)\nor { break } { ident(z) }\nz := word()\nident(z)':                              'int ?'
		'for z := 0; z < 2; z = Foo{num: 1}\n.num { ident(z) }\nz := word()\nident(z)':                                  'int ?'
		'for z := 0; z < 2 { ident(z)\nz++ }\nz := word()\nident(z)':                                                    'int ?'
		'for z := 0; ; z++ { ident(z)\nbreak }\nz := word()\nident(z)':                                                  'int ?'
		'for z := 0; z < 2; z++, y++ { ident(z) }\nz := word()\nident(z)':                                               'int ?'
		'for z := 0; z < 2\n{ ident(z) }\nz := word()\nident(z)':                                                        'int ?'
		'for z := 0\nz < 2\nz++ { ident(z) }\nz := word()\nident(z)':                                                    'int ?'
		'for z := 0; z < 2; z++\n{ ident(z) }\nz := word()\nident(z)':                                                   'int ?'
		'for z := 0; z < next(\na: 1\nb: 2\n); z++ { ident(z) }\nz := word()\nident(z)':                                 'int ?'
		'for z := 0; z < 2; z += "\${z}".len { ident(z) }\nz := word()\nident(z)':                                       'int ?'
		// Another group in braces after the body, on the next line and on the line where the body ends.
		'for z := 0; z < 1; z++ { ident(z) }\nif yes() { z := word()\nident(z) }':                                       'int ?'
		'for z := 0; z < 1; z++ { ident(z) } if yes() { z := word()\nident(z) }':                                        'int ?'
		'for z := 0; z < 1; z++ { ident(z) } y := h() or { z := word()\nident(z) }':                                     'int ?'
		'if true { for z := 0; z < 1; z++ { ident(z) } } if yes() { z := word()\nident(z) }':                            'int ?'
		'for z := 0; z < next(\n1\n); z++ { for y := 0; y < 2; y++ { ident(y) }\nident(z) }\ny := word()\nident(y)':     'int int ?'
		// More than one way to end a loop header, and a function literal's blocks.
		'for z := Foo{num: 0}; z.num < 1; { ident(z)\nbreak }\nz := word()\nident(z)':                                   'Foo ?'
		'for z := 0; z < 1; z = next(z) or { break } { ident(z) }\nz := word()\nident(z)':                               'int ?'
		'for z := 0; z < 2; z += fn () int { return 1 }() { ident(z) }\nz := word()\nident(z)':                          'int ?'
		'for z := 0; z < 2; z += Foo{num: 1}.num { ident(z) }\nz := word()\nident(z)':                                   'int ?'
		'for z := 0; z < 2; z += if z > 5 { 9 } else { 1 } { ident(z) }\nz := word()\nident(z)':                         'int ?'
		'for z := 0; z < 1; z++ { ident(z) } z := word()\nident(z)':                                                     'int ?'
		'for z := 0; z < 1; z++ { ident(z) } *p = 1\nz := word()\nident(z)':                                             'int ?'
		'for z := 0; z < 1; z++ { ident(z) } (word()).len\nz := word()\nident(z)':                                       'int ?'
		'for z := 0; z < 2; z += f(Foo{num: 1}) { ident(z) }\nz := word()\nident(z)':                                    'int ?'
		'for z := 0; z < 2; z += g(Foo{num: 1}, 2) { ident(z) }\nz := word()\nident(z)':                                 'int ?'
		'for z := 0; z < 2; z += [Foo{num: 1}][0].num { ident(z) }\nz := word()\nident(z)':                              'int ?'
		'for z := 0; z < 2; z += {"a": 1}["a"] { ident(z) }\nz := word()\nident(z)':                                     'int ?'
		'for z := 0; z < 2; z += h() or { 0 } + 1 { ident(z) }\nz := word()\nident(z)':                                  'int ?'
		'for y, z := 0, 1; y < 1; y++ { ident(z) }\nz := word()\nident(z)':                                              'int ?'
		'for z := 0; z < fn () int { a := 1; return a }(); z++ { ident(z) }\nz := word()\nident(z)':                     'int ?'
		'for z := 0; z < fn () int { for y := 0; y < 1; y++ { }\nreturn 1 }(); z++ { ident(z) }\nz := word()\nident(z)': 'int ?'
		'for z := 0; z < 2; z = h() or { for y in 0 .. 2 { }\n1 } { ident(z) }\nz := word()\nident(z)':                  'int ?'
		'for z := 0; z < 2; z = h() or { for y in xs { }\n1 } { ident(z) }\nz := word()\nident(z)':                      'int ?'
		'f := fn () { if true { z := 3; ident(z) }\nz := word()\nident(z) }\nf()\nident(1)':                             'int int ?'
		'if yes() or { z := 3; ident(z) == 3 } { z := word()\nident(z) }':                                               'int ?'
		'if yes() or { z := 3; ident(z); for y in xs { }\nw()\nh() or { 0 } == 1 } { z := word()\nident(z) }':           'int ?'
	} {
		assert generic_call_scope_types('fn main() {\n${body}\n}\n') == expected, body
	}
}

fn test_fastc_generic_call_keeps_the_type_of_a_local_whose_block_is_open() {
	for body, expected in {
		'z := 3\nif true { y := "y"; ident(y) }\nident(z)':                                   'string int'
		'z := Foo{num: 2}\nident(z)\nif true { ident(z) }\nident(z)':                         'Foo Foo Foo'
		'z := 3\ns := "\${z}"\nident(z)':                                                     'int'
		'z := 3\nm := {"a": 1}\nident(z)':                                                    'int'
		'for z := 0; z < 1; z++ { if z == 0 { println("in") }\nident(z) }':                   'int'
		'for z := 0; z < Foo{num: 1}.num; z++ { ident(z) }':                                  'int'
		'for z := Foo{num: 0}; z.num < 1; { ident(z)\nbreak }\nident(true)':                  'Foo bool'
		'for z := 0; z < 1; z = next(z) or { break } { ident(z) }\nident(true)':              'int bool'
		'for z := 0; z < 2; z += if z > 5 { 9 } else { 1 } { ident(z) }\nident(true)':        'int bool'
		'for z := 0; z < 2; z += if z > 5 { 9 } else if z > 4 { 8 } else { 1 } { ident(z) }': 'int'
		'for z := 0; z < 2; z += unsafe { fs[0] } as int { ident(z) }\nident(true)':          'int bool'
		'for z := 0; z < 2; z += unsafe { m["a"] } or { break } { ident(z) }\nident(true)':   'int bool'
		'for y, z := 0, 1; y < 1; y++ { ident(z) }\nident(true)':                             'int bool'
		'z := 3\nf := fn () string { z := "in"; return ident(z) }\nf()\nident(z)':            'string int'
		'z := 3\nf := fn () { if true { z := "in"; ident(z) } }\nf()\nident(z)':              'string int'
		'z := 3\nf := fn () { z := "in"\nif true { }\nident(z) }\nf()\nident(z)':             'string int'
		'z := 3\nz := "w"\nf := fn () { }\nident(z)\nident(true)':                            'bool ?'
		'z := "w"\nident(z.len)\nident(true)':                                                'bool ?'
		'ident(1) }\nfn show(ident Foo) { f := fn () { }\nident("w")':                        'int'
		'z := 3\nif true { y := "y"; both(z, y) }\nboth(z, z)':                               'int,string int,int'
		'for x in xs { z := x }\nz := "a"\nif true { }\nident(z)':                            'string'
		'for z := 0; z < 1; z++ { ident(z) } }\nfn show(z string) { if true { } ident(z)':    'int string'
	} {
		assert generic_call_scope_types('fn main() {\n${body}\n}\n') == expected, body
	}
	assert generic_call_scope_types('fn show(z int) {\nif true { y := "y"; ident(y) }\nident(z)\n}\n') == 'string int'
	// A parameter ends with its function.
	assert generic_call_scope_types('fn show(z int) { ident(z) }\nconst z = word()\nconst c = ident(z)\n') == 'int ?'
}

fn test_fastc_generic_call_reads_the_type_of_a_range_loop_variable() {
	for body, expected in {
		'if true { z := "w"; ident(z) }\nfor z in 0 .. 2 { ident(z) }\nz := word()\nident(z)': 'string int ?'
		'for z in 0 .. 2 { ident(z) }\nident(true)':                                           'int bool'
		'n := 2\nfor z in 0 .. n { ident(z) }':                                                'int'
		// V takes the type of an end that is no literal.
		'for z in 0 .. small { ident(z) }\nfor z in 0 .. 2 { ident(z) }':                      'u8 int'
		// A range the scan does not read leaves the call unresolved.
		'for z in 0 .. c { ident(z) }\nident(1)':                                              'int ?'
		'for z in 0 .. xs.len { ident(z) }\nident(1)':                                         'int ?'
		'for z in 0 .. 2 + small { ident(z) }\nident(1)':                                      'int ?'
		'for z in u8(0) .. 2 { ident(z) }\nident(1)':                                          'int ?'
		'for z in 0.5 .. 2 { ident(z) }\nident(1)':                                            'int ?'
		'for z in 0 .. 2.5 { ident(z) }\nident(1)':                                            'int ?'
		'for z in [0, 1] { ident(z) }\nident(1)':                                              'int ?'
		'n := 2\nn := "w"\nfor z in 0 .. n { ident(z) }\nident(1)':                            'int ?'
		// A range ends in an integer, so another type was read from a part of the local's value.
		'n := "abc".len\nfor z in 0 .. n { ident(z) }\nident(1)':                              'int ?'
		'n := Foo{num: 2}.num\nfor z in 0 .. n { ident(z) }\nident(1)':                        'int ?'
		'n := ident(Foo{num: 2}).num\nfor z in 0 .. n { ident(z) }\nident(1)':                 'Foo int ?'
		'a, n := "x", 2\nfor z in 0 .. n { ident(z) }\nident(1)':                              'int ?'
		'if n := o { for z in 0 .. n { ident(z) } }\nident(1)':                                'int ?'
		'n := 2\nfor z in 0 .. n { ident(z) }\nfor y in 0 .. small { ident(y) }':              'int u8'
	} {
		assert generic_call_scope_types('fn run(small u8) {\n${body}\n}\n') == expected, body
	}
	// An end of unknown type records nothing.
	assert generic_call_scope_types('fn run(z string, big &int) {\nfor z in 0 .. big { }\nident(z)\n}\n') == 'string'
	// A file that ends in a string in a loop's header, where the scanner stands past the last byte.
	assert generic_call_scope_types('fn main() { ident(1)\nfor z := 0; z < "\${z}') == 'int'
}

fn test_fastc_generic_call_scan_reads_only_calls_it_can_type() {
	for body, expected in {
		'w("ident")\nident(1)':              'int'
		'm.ident(1)\nident(true)':           'bool'
		'g(ident)\nident(1)':                'int ?'
		'ident[int](1)\nident["a"](1)':      'int ?'
		'ident[[]int](xs)\nident(1)':        'int ?'
		'ident[int; 1](xs)\nident(true)':    'bool ?'
		'ident(-1)\nident(1)':               'int ?'
		'z := 3\nident(&z)\nident(1)':       'int ?'
		'g(both)\nident(1)':                 'int ?'
		'g(ident, 3)\nident(true)':          'bool ?'
		'ident(unsafe { 3 })\nident(true)':  'bool ?'
		'w("\${a}ident\${b}")\nident(1)':    'int'
		'fs[0] := 3\nident(0)\nident(true)': 'int bool'
	} {
		assert generic_call_scope_types('fn main() {\n${body}\n}\n') == expected, body
	}
	ident := 'fn ident[T](x T) T { return x }\n'
	both := 'fn both[A, B](a A, b B) string { return "" }\n'
	not_inferred := 'fastc cannot infer generic type arguments for `both` in scope.v; use explicit type arguments'
	// A call inside a generic function gets its type with that function.
	pair := 'fn pair[A, B](a A, b B) { ident(a)\nident(b) }\n'
	assert generic_call_types([pair + ident + 'fn main() { ident(1) }\n'], 2) == 'int ?'
	assert generic_call_types(['fn both[A, B](a A, b B) string { return both(a, b) }\n'], 1) == '?'
	// Outside one, a call with several type parameters has to be typed.
	assert generic_call_types([both + 'fn main() { both(1) }\n'], 1) == not_inferred
	assert generic_call_types(['fn main() { both(xs, xs) }\n' + both], 1) == not_inferred
	assert generic_call_types([both, 'fn main() { both(xs, xs) }\n'], 1) == not_inferred
	untyped := 'fn both[A, B](n int, b B) string { return "" }\n'
	assert generic_call_types([untyped + 'fn main() { both(1, "w") }\n'], 1) == not_inferred
	// The first argument is not the one typed by `T`.
	nth := 'fn nth[T](n int, x T) T { return x }\n'
	assert generic_call_types([nth + 'fn main() { nth(3, "w") }\n'], 1) == '?'
}

fn test_fastc_generic_call_scan_matches_a_method_by_its_receiver() {
	method := 'struct Foo { num int }\nfn (f Foo) pick[T](x T) T { return x }\n'
	for function, expected in {
		'fn show(f Foo) { f.pick(3) }\n':               'int'
		// Another type's method, and a plain function, of the same name.
		'fn show(g Bar) { g.pick(3) }\n':               ''
		'fn show(f Foo) { println(f.num)\npick(3) }\n': ''
	} {
		assert generic_call_types([method + function], 1) == expected, function
	}
	// The receiver is a call's result, not the string before it.
	text := 'fn (s string) pick[T](x T) T { return x }\n'
	assert generic_call_types([text + 'fn show(s string) { s.pick(3) }\n'], 1) == 'int'
	assert generic_call_types([text + 'fn show() { w("a").pick(3) }\n'], 1) == ''
}

fn test_fastc_generic_call_scan_records_where_each_call_is() {
	prefs := pref.new_preferences()
	generics := 'fn ident[T](x T) T { return x }\nfn both[A, B](a A, b B) { }\n'
	calls := 'fn main() { ident[int](1)\nident(2)\nboth(3, true) }\n'
	mut by_name := map[string]FastcGenericFn{}
	for generic in fastc_scan_generic_fns(generics, 'a.v', prefs, 0) {
		by_name[generic.name] = generic
	}
	scan := fastc_scan_generic_calls_of_file([
		FastcSourceFile{
			path:   'a.v'
			source: generics
		},
		FastcSourceFile{
			path:   'b.v'
			source: calls
		},
	], prefs, 1, by_name)
	assert scan.error_message == ''
	assert scan.calls.map('${it.source_index}:${it.name}:${calls[it.start..it.end]}') == [
		'1:ident:ident[int]',
		'1:ident:ident',
		'1:both:both',
	]
}

// A `)` on its own line follows a `;` of the scanner. One written in the source is an error in V.
fn test_fastc_generic_call_scan_types_a_call_closed_on_its_own_line() {
	for call, types in {
		'ident(\nz\n)':                  'int'
		'ident(\nz // note\n)':          'int'
		'ident(\nmut z\n)':              'int'
		'ident(\nFoo{num: 1}\n)':        'Foo'
		'ident(\n"w"\n)':                'string'
		'ident(z;)':                     '?'
		'ident(z; \n)':                  '?'
		'both(\nz,\n"w"\n)':             'int,string'
		'both(\n"w",\nz\n)':             'string,int'
		'both(\n1 + 0.5,\n2 * 3\n)':     'f64,int'
		'both(\nz,\nFoo{\nnum: 1\n}\n)': 'int,Foo'
		'both(\nz,\nmut z\n)':           'int,int'
	} {
		assert generic_call_scope_types('fn main() {\nz := 3\n${call}\n}\n') == types, call
	}
	assert generic_call_scope_types('fn main() {\nz := 3\nboth("w", z;)\n}\n').contains('cannot infer generic type arguments')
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
	for z in 5 .. 6 {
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
	assert run.output.trim_space().split_into_lines() == ['3', 'w', '0', '5', 'true', '1x'], run.output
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
