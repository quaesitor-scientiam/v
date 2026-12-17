module fastc

import os
import v.cmdexec
import v.flat
import v.pref
import v.scanner
import v.token

const generic_on_demand_root = os.join_path(os.vtmp_dir(), 'fastc_generic_on_demand_${os.getpid()}')

const generic_on_demand_prelude = 'module main

struct Foo {
mut:
	num int
}

fn (f Foo) twice() int {
	return f.num * 2
}

enum Kind {
	one
	two
}

type Any = int | string

interface Numbered {
	num int
}

fn add(a int, b int) int {
	return a + b
}

fn both[A, B](a A, b B) string {
	return "\${a}\${b}"
}
'

fn testsuite_begin() {
	os.mkdir_all(generic_on_demand_root) or { panic(err) }
}

fn testsuite_end() {
	os.rmdir_all(generic_on_demand_root) or {}
}

// generic_on_demand_build writes `files` to a folder, builds `entry` in it, or the folder when that
// is empty, with FastC and returns the compiler's result and the program's path.
fn generic_on_demand_build(name string, files map[string]string, entry string) (os.Result, string) {
	folder := os.join_path(generic_on_demand_root, name)
	os.mkdir_all(folder) or { panic(err) }
	for file, source in files {
		os.mkdir_all(os.dir(os.join_path(folder, file))) or { panic(err) }
		os.write_file(os.join_path(folder, file), source) or { panic(err) }
	}
	program := os.join_path(generic_on_demand_root, '${name}_program')
	input := if entry == '' { folder } else { os.join_path(folder, entry) }
	return cmdexec.run_in_merged_with_env(@VEXE, ['-b', 'fastc', '-gc', 'none', '-o', program,
		input], '', {
		'VFLAGS':  ''
		'VOSARGS': ''
	}), program
}

// A generic function of its own per case, so that each is typed on demand by the calls shown.
const generic_on_demand_cases = {
	// A call's result, also where a closed block had a local of the same name.
	'if true {\nz := 3\nprintln(z)\n}\nz := add(1, 2)\nprintln(both(z, "x"))':                                             [
		'3',
		'3x',
	]
	'for z in [4, 5] {\nprintln(both(z, "x"))\n}':                                                                         [
		'4x',
		'5x',
	]
	'xs := [4, 5]\nfor z in 0 .. xs.len {\nprintln(both("x", z))\n}':                                                      [
		'x0',
		'x1',
	]
	'z := number()\ny := add(1, 2)\nprintln(both(z, y))\nprintln(both(y, z))':                                             [
		'0.53',
		'30.5',
	]
	'z := kind()\nprintln(both(z, 1))':                                                                                    [
		'two1',
	]
	'z := anything()\nprintln(both(z, 1))':                                                                                [
		'Any(7)1',
	]
	'w := add(1, 2)\nf := fn [w] () {\nprintln(both(w, "x"))\n}\nf()':                                                     [
		'3x',
	]
	'z := add(1, 2)\nprintln(both[int, string](5, "y"))\nprintln(both(z, "x"))':                                           [
		'5y',
		'3x',
	]
	'z := add(1, 2)\nprintln(one_type(z))':                                                                                [
		'3s',
	]
	// Statements, and results that name the type parameters.
	'z := add(1, 2)\nsay(z, "x")\nsay[int, string](4, "y")':                                                               [
		'3x',
		'4y',
	]
	'z := add(1, 2)\nprintln(second("a", z) + 1)\nprintln(second(z, "q"))':                                                [
		'4',
		'q',
	]
	'z := add(1, 2)\nprintln(list("a", z))\nprintln(table("a", z))':                                                       [
		'[3, 3]',
		"{'a': 3}",
	]
	'z := add(1, 2)\nq, w := swap("a", z)\nprintln(q)\nprintln(w)':                                                        [
		'3',
		'a',
	]
	'z := add(1, 2)\nprintln(maybe("a", z) or { 9 })\nprintln(result(z, "a") or { 9 })':                                   [
		'3',
		'3',
	]
	// `spawn` reads the name of its function by itself.
	'z := add(1, 2)\nu := spawn both(z, "y")\nprintln(u.wait())\nv := spawn both[int, string](z, "w")\nprintln(v.wait())': [
		'3y',
		'3w',
	]
	// A function type that has a name, and a raw pointer, are types like any other.
	'cb := callback()\nprintln(second(cb, "q"))\np := unsafe { nil }\nprintln(second(p, 4))':                              [
		'q',
		'4',
	]
	'z := add(1, 2)\nprintln(waits("a", z)["a"])':                                                                         ['3']
	// A field of the same name is no call.
	'n := Named2{both: 5}\nprintln(n.both)':                                                                               ['5']
	'z := add(1, 2)\nprintln(down("e", z))':                                                                               ['e..3..']
	// Inside a generic body, a call that needs no type runs untyped, and a map gives two types.
	'println(count([1, 2]))\nprintln(size({"a": 0.5}))':                                                                   [
		'2',
		'0.5',
	]
	// A field holding a function may have the name of a generic one.
	'z := add(1, 2)\nc := Calls{both: add, size: three}\nprintln(c.both(z, 4))\nprintln(c.size())':                        [
		'7',
		'3',
	]
	// A method with the name of a generic function is not that function.
	'println(mark(1, "x"))\nif three() == 4 {\nprintln(Calls{}.mark[int, string](2, "y"))\n}':                             ['function 1x']
	'println(untyped([1, 2]))':                                                                                            ['30']
	'println(matched([1, 2]))':                                                                                            ['a1']
	// A number with an exponent is an `f64`, and a hexadecimal one with an `e` is not.
	'z := add(1, 2)\nprintln(both(25e-1, z))\nprintln(both(0x1e, z))':                                                     [
		'2.53',
		'303',
	]
	// A generic with one type parameter may run untyped, and so may the calls in its body.
	'println(hold(three))\nprintln(room(chan int{cap: 4}))':                                                               [
		'5',
		'4',
	]
	'z := add(1, 2)\nprintln(helper.keep(z, "i"))':                                                                        ['9']
	// The untyped copy of a generic that uses a field or method of `T` is no C.
	'mut f := Foo{num: 4}\nz := add(1, 2)\nbump(mut f, z)\nvia(mut f)\nprintln(f.num)':                                    ['8']
	'z := numbered()\nprintln(read(z, 1))':                                                                                [
		'6',
	]
	'f := make()\nprintln(doubled(f))':                                                                                    [
		'8',
	]
	'mut g := make()\nraise(mut g)\nprintln(g.twice())':                                                                   [
		'10',
	]
}

const generic_on_demand_functions = '
type Callback = fn (int) int

struct Named2 {
	both int
}

fn plus_one(n int) int {
	return n + 1
}

fn callback() Callback {
	return plus_one
}

fn waits[A, B](a A, b B) map[A]helper.Size {
	return {a: helper.Size(3)}
}

fn length[A, B](a []A, b B) int {
	return a.len
}

fn count[T](xs []T) int {
	return length(xs, 1)
}

fn down[A, B](a A, n B) string {
	if n <= 0 {
		return "\${a}"
	}
	return down(a, n - 1) + "." + if n == 1 { ".3" } else { "" }
}

struct Calls {
	both fn (int, int) int = unsafe { nil }
	size fn () int = unsafe { nil }
}

fn mark[A, B](a A, b B) string {
	return "function \${a}\${b}"
}

fn (c Calls) mark[A, B](a A, b B) string {
	return "method"
}

fn three() int {
	return 3
}

fn five[A, B](a A, b B) int {
	return 5
}

fn untyped[T](xs []T) int {
	return five(@FN, 1) + five(if xs.len > 1 { "a" } else { "b" }, 1) + five((if xs.len > 1 { "a" } else { "b" }), 1) + five("\${xs.len}", 1) +
		five(three, xs) + five(xs.len, xs)
}

fn matched[T](xs []T) string {
	return both(match xs.len { 2 { "a" } else { "b" } }, 1)
}

fn hold[T](f fn () T) int {
	f()
	return five(1, f)
}

fn room[T](c chan T) int {
	return c.cap
}

fn first_value[K, V](m map[K]V) V {
	for _, v in m {
		return v
	}
	return V{}
}

fn size[T](m map[string]T) T {
	return first_value(m)
}

fn number() f64 {
	return 0.5
}

fn kind() Kind {
	return .two
}

fn anything() Any {
	return Any(7)
}

fn numbered() Numbered {
	return Foo{num: 5}
}

fn make() Foo {
	return Foo{num: 4}
}

fn one_type[T](x T) string {
	return both(x, "s")
}

fn say[A, B](a A, b B) {
	println("\${a}\${b}")
}

fn second[A, B](a A, b B) B {
	return b
}

fn list[A, B](a A, b B) []B {
	return [b, b]
}

fn table[A, B](a A, b B) map[A]B {
	return {a: b}
}

fn swap[A, B](a A, b B) (B, A) {
	return b, a
}

fn maybe[A, B](a A, b B) ?B {
	return b
}

fn result[A, B](a A, b B) !A {
	return a
}

fn bump[A, B](mut a A, b B) {
	a.num += b
}

fn via(mut f Foo) {
	z := add(0, 1)
	bump(mut f, z)
}

fn read[A, B](a A, b B) int {
	return a.num + b
}

fn doubled[T](a T) int {
	return a.twice()
}

fn raise[T](mut a T) {
	a.num += 1
}
'

const generic_on_demand_helper = 'module helper

pub type Size = int

pub fn apply[A, B](a []A, f fn (A) B) int {
	return a.len
}

pub fn keep[A, B](a A, b B) int {
	return 9
}
'

fn test_fastc_directory_build_types_a_generic_call_by_its_variables() {
	$if !macos && !linux {
		return
	}
	mut source := generic_on_demand_prelude + generic_on_demand_functions
	mut expected := []string{}
	mut calls := []string{}
	for body, lines in generic_on_demand_cases {
		source += '\nfn case_${calls.len}() {\n${body}\n}\n'
		calls << 'case_${calls.len}()'
		expected << lines
	}
	source += '\nfn main() {\n${calls.join('\n')}\n}\n'
	build, program := generic_on_demand_build('typed', {
		'v.mod':           "Module { name: 'typed' }"
		'main.v':          source.replace_once('module main', 'module main\n\nimport helper')
		'helper/helper.v': generic_on_demand_helper
	}, '')
	assert build.exit_code == 0, build.output
	run := cmdexec.run(program, [])
	assert run.exit_code == 0, run.output
	assert run.output.trim_space().split_into_lines() == expected
}

// The scanner adds a `;` at the line end before a `)` on its own line, which is no part of the
// argument.
fn test_fastc_directory_build_types_a_generic_call_closed_on_its_own_line() {
	$if !macos && !linux {
		return
	}
	mut body := ''
	mut expected := []string{}
	for call, line in {
		'one_type(\n5\n)':                          '5s'
		'one_type(\nz\n)':                          '3s'
		'one_type(\nz // note\n\n)':                '3s'
		'one_type(\nz,\n)':                         '3s'
		'one_type(\nnumber()\n)':                   '0.5s'
		'one_type(\n(z\n)\n)':                      '3s'
		'one_type(\nadd(\nz,\n2\n)\n)':             '5s'
		'one_type(\none_type(\nz\n)\n)':            '3ss'
		'both(\nz,\ny\n)':                          '30.5'
		'both(\nz,\ny,\n)':                         '30.5'
		'both(\n5,\n"x"\n)':                        '5x'
		'both(\n5,\nz\n)':                          '53'
		'both(\n1 + 0.5,\n2 * 3\n)':                '1.56'
		'both(\n5,\nFoo{num: 3}\n).len':            '18'
		'both[int, string](\nz,\n"x"\n)':           '3x'
		'second(\n"q",\nz\n)':                      '3'
		'(spawn both(\nz,\n"x"\n)).wait()':         '3x'
		'doubled(\nf\n)':                           '8'
		'h.keep_of(\nz\n)':                         '3'
		'one_type({\nKind.one: z\n.two: 4\n})':     '{one: 3, two: 4}s'
		'one_type({\n"a": z\n"b": 4\n})':           "{'a': 3, 'b': 4}s"
		'count(\n[1, 2]\n)':                        '2'
		'total(\n1,\nz\n)':                         '4'
		'if z > 5 { "" } else { one_type(\nz\n) }': '3s'
	} {
		body += 'println(${call})\n'
		expected << line
	}
	source := generic_on_demand_prelude + generic_on_demand_functions + '
struct Keeper {}

fn (k Keeper) keep_of[T](a T) T {
	return a
}

fn total[T](n int, a T) T {
	return a + n
}

fn main() {
z := add(1, 2)
y := number()
f := make()
h := Keeper{}
${body}mut g := make()
raise(
mut g
)
bump(
mut g,
z
)
println(g.num)
}
'
	expected << '8'
	build, program := generic_on_demand_build('split', {
		'v.mod':           "Module { name: 'split' }"
		'main.v':          source.replace_once('module main', 'module main\n\nimport helper')
		'helper/helper.v': generic_on_demand_helper
	}, '')
	assert build.exit_code == 0, build.output
	run := cmdexec.run(program, [])
	assert run.exit_code == 0, run.output
	assert run.output.trim_space().split_into_lines() == expected
}

// The untyped function would print addresses, so a call that stays untyped has to be refused.
fn test_fastc_directory_build_refuses_a_generic_call_it_cannot_type() {
	$if !macos && !linux {
		return
	}
	for i, body in ['println(both(add, 1))', 'println(both(@FN, 1))',
		'z := add(1, 2)\nprintln(both(@FN, z))', 'both(add, 1)',
		'f := fn () string {\nreturn both(add, 1)\n}\nprintln(f())',
		't := spawn both(add, 1)\nprintln(t.wait())', 'z := add(1, 2)\nprintln(both(z, add))',
		'println(add(both(add, 1).len, 1))'] {
		build, _ := generic_on_demand_build('refused_${i}', {
			'main.v': '${generic_on_demand_prelude}\nfn main() {\n${body}\n}\n'
		}, '')
		assert build.exit_code != 0, body
		assert build.output.contains('cannot infer generic type arguments for `both`'), build.output
		assert build.output.contains('use explicit type arguments'), build.output
	}
}

const generic_on_demand_boxes = '
struct Box[T] {
	v T
}

struct Pair[A, B] {
	a A
	b B
}

struct Boxer {}

fn (b Boxer) text[T](a T) string {
	x := Box[T]{v: a}
	return "\${x.v}"
}

fn pair[A, B](a A, b B) Pair[A, B] {
	return Pair[A, B]{a: a, b: b}
}

fn boxed[A, B](a A, b B) string {
	x := Box[A]{v: a}
	return "\${x.v}\${b}"
}

fn boxes[A, B](a A, b B) string {
	mut x := []Box[A]{}
	x << Box[A]{v: a}
	return "\${x[0].v}\${b}"
}

fn inline[A, B](a A, b B) string {
	return "\${Box[A]{v: a}.v}\${b}"
}

fn box_one[T](a T) string {
	x := Box[T]{v: a}
	return "\${x.v}"
}

fn over_one[A, B](a A, b B) string {
	return box_one(a) + "\${b}"
}

fn over_two[A, B](a A, b B) string {
	return boxed(a, b)
}

fn over_method[A, B](a A, b B) string {
	return Boxer{}.text(a) + "\${b}"
}
'

const generic_on_demand_two_in_one = '
fn two_in_one[T](a T) string {
	return boxed(a, "s")
}
'

// The struct pass makes copies of a generic struct for the types it reads in the source. Where only the
// parser knows a call's types, the program is generated again with the copies that the function needs.
fn test_fastc_directory_build_makes_the_struct_copies_of_a_call_it_types() {
	$if !macos && !linux {
		return
	}
	boxes := 'module main\n${generic_on_demand_boxes}'
	for i, name in ['boxed', 'boxes', 'inline', 'over_one', 'over_two', 'over_method', 'pair'] {
		call := if name == 'pair' { 'pair(z, "x").b' } else { '${name}(z, "x")' }
		build, program := generic_on_demand_build('boxes_${i}', {
			'main.v':  '${generic_on_demand_prelude}\nfn main() {\nz := add(1, 2)\nprintln(${call})\n}\n'
			'boxes.v': boxes
		}, '')
		assert build.exit_code == 0, build.output
		assert cmdexec.run(program, []).output.trim_space() == if name == 'pair' {
			'x'
		} else {
			'3x'
		}, name
	}
	// The second call has no types before the copy for the first exists, and so on.
	chain, chain_program := generic_on_demand_build('boxes_chain', {
		'main.v':  '${generic_on_demand_prelude}\nstruct Lid[T] {\nw T\n}\n\nfn into_box[A, B](a A, b B) Box[A] {\nreturn Box[A]{v: a}\n}\n\nfn into_lid[A, B](a A, b B) Lid[A] {\nreturn Lid[A]{w: a}\n}\n\nfn show[A, B](a A, b B) string {\nx := Lid[A]{w: a}\nreturn "\${x.w.w.v}\${b}"\n}\n\nfn main() {\nz := add(1, 2)\nx := into_box(z, "q")\ny := into_lid(x, "q")\nprintln(show(y, "x"))\n}\n'
		'boxes.v': boxes
	}, '')
	assert chain.exit_code == 0, chain.output
	assert cmdexec.run(chain_program, []).output.trim_space() == '3x'
	known, program := generic_on_demand_build('boxes_known', {
		'main.v':  '${generic_on_demand_prelude}\nfn main() {\nz := add(1, 2)\nk := Box[int]{v: 9}\nprintln(k.v)\nprintln(boxed(z, "x"))\nprintln(over_two(z, "y"))\n}\n'
		'boxes.v': boxes
	}, '')
	assert known.exit_code == 0, known.output
	assert cmdexec.run(program, []).output.trim_space().split_into_lines() == ['9', '3x', '3y']
	// The only call for the parser, in the first file, has a variable whose type gets a plain name with
	// the copy.
	local, local_program := generic_on_demand_build('boxes_local', {
		'main.v':  '${generic_on_demand_prelude}\nfn unbox[A, B](a A, b B) string {\nreturn "\${a.v}\${b}"\n}\n\nfn main() {\nk := Box[int]{v: 4}\nprintln(unbox(k, "x"))\n}\n'
		'other.v': boxes
	}, '')
	assert local.exit_code == 0, local.output
	assert cmdexec.run(local_program, []).output.trim_space() == '4x'
}

// An earlier local of the same name has ended, so the call scan does not know the type of `z`.
fn test_fastc_directory_build_makes_the_struct_copies_after_a_block_with_the_same_name() {
	$if !macos && !linux {
		return
	}
	build, program := generic_on_demand_build('boxes_block', {
		'main.v': '${generic_on_demand_prelude}${generic_on_demand_boxes}\nfn main() {\nif add(1, 1) == 2 {\nz := 5\nprintln(z)\n}\nz := add(1, 2)\nprintln(boxed(4, "y"))\nprintln(boxed(z, "x"))\n}\n'
	}, '')
	assert build.exit_code == 0, build.output
	assert cmdexec.run(program, []).output.trim_space().split_into_lines() == ['5', '4y', '3x']
}

// The second generation starts from nothing: what the first one found for C code is found again.
fn test_fastc_directory_build_makes_the_struct_copies_of_a_program_with_c_code() {
	$if !macos && !linux {
		return
	}
	c_code := '\n#flag -I @VMODROOT\n#include "extra.h"\n\nfn C.extra_twice(n i32) i32\n\nfn main() {\nz := add(1, 2)\nprintln(CALL)\nprintln(C.extra_twice(21))\n}\n'
	mut sources := []string{}
	for i, call in ['boxed(z, "x")', 'boxed[int, string](z, "x")'] {
		build, program := generic_on_demand_build('boxes_c_${i}', {
			'v.mod':   "Module { name: 'boxes_c' }"
			'extra.h': 'static int extra_twice(int n) { return n * 2; }\n'
			'main.v':  generic_on_demand_prelude + generic_on_demand_boxes + c_code.replace_once('CALL', call)
		}, '')
		assert build.exit_code == 0, build.output
		assert cmdexec.run(program, []).output.trim_space().split_into_lines() == ['3x', '42']
		c_file := program + '.c'
		emitted := cmdexec.run_in_merged_with_env(@VEXE, ['-b', 'fastc', '-gc', 'none', '-o', c_file,
			program.trim_string_right('_program')], '', {
			'VFLAGS':  ''
			'VOSARGS': ''
		})
		assert emitted.exit_code == 0, emitted.output
		sources << (os.read_file(c_file) or { panic(err) }).replace('boxes_c_1', 'boxes_c_0')
	}
	assert sources[0] == sources[1]
}

// The limits are for instances inside each other, not for how many a program has.
fn test_fastc_directory_build_makes_the_struct_copies_of_many_types() {
	$if !macos && !linux {
		return
	}
	mut makers := ''
	mut calls := ''
	types := ['int', 'i8', 'i16', 'i32', 'i64', 'u8', 'u16', 'u32', 'u64', 'f32', 'f64']
	for i, typ in types {
		makers += 'fn make_${i}() ${typ} {\nreturn ${typ}(3)\n}\n\n'
		calls += 'z_${i} := make_${i}()\nprintln(boxed(z_${i}, "x"))\n'
	}
	mut items := ''
	mut item_calls := ''
	for i in 0 .. 60 {
		items += 'struct Item${i} {\nn int\n}\n\n'
		item_calls += 'x += box_item[Item${i}](Item${i}{n: 1})\n'
	}
	build, program := generic_on_demand_build('boxes_many', {
		'v.mod':           "Module { name: 'boxes_many' }"
		'helper/helper.v': 'module helper\n\nstruct Box[T] {\nv T\n}\n\n${items}fn box_item[T](a T) int {\nx := Box[T]{v: a}\nreturn x.v.n\n}\n\npub fn many[T](a T) int {\nmut x := 0\n${item_calls}return x\n}\n'
		'main.v':          generic_on_demand_prelude.replace_once('module main', 'module main\n\nimport helper') + generic_on_demand_boxes + '\n${makers}fn main() {\n${calls}println(helper.many[int](3))\n}\n'
	}, '')
	assert build.exit_code == 0, build.output
	lines := cmdexec.run(program, []).output.trim_space().split_into_lines()
	assert lines.len == 12, lines.str()
	for line in lines[..11] {
		assert line in ['3x', '3.0x'], line
	}
	assert lines[11] == '60'
}

// No set of copies is enough for a function that calls itself with a larger type each time.
fn test_fastc_directory_build_refuses_a_generic_call_that_needs_endless_struct_copies() {
	$if !macos && !linux {
		return
	}
	for i, row in [
		['return grow[Box[A], B](x, b, n - 1)', 'grow(z, "x", 2)'],
		['return grow[Box[A], B](x, b, n - 1)', 'grow[int, string](z, "x", 2)'],
		// The parser itself finds no end of arrays.
		['return grow[[]A, B]([a], b, n - 1)', 'grow(z, "x", 2)'],
		// The type doubles in length each time.
		['return grow[Pair[A, A], B](Pair[A, A]{a: a, b: a}, b, n - 1)', 'grow(z, "x", 2)'],
		// Each of the two calls has no end.
		[
			'return grow[Box[A], B](x, b, n - 1) + grow[Pair[A, B], B](Pair[A, B]{a: a, b: b}, b, n - 1)',
			'grow(z, "x", 2)',
		],
		['return grow(x, b, n - 1)', 'grow(z, "x", 2)'],
	] {
		build, _ := generic_on_demand_build('boxes_endless_${i}', {
			'main.v': '${generic_on_demand_prelude}${generic_on_demand_boxes}\nfn grow[A, B](a A, b B, n int) string {\nx := Box[A]{v: a}\nif n == 0 {\nreturn "end"\n}\n${row[0]}\n}\n\nfn main() {\nz := add(1, 2)\nprintln(${row[1]})\n}\n'
		}, '')
		assert build.exit_code == 1, '${row[0]} ${row[1]}: ${build.output}'
		assert build.output.contains('fastc cannot instantiate `grow`: its generic calls are nested too deeply'), build.output
	}
}

// A generic type named without type arguments makes no copy, also not with types written at the call.
// Only a function that the program runs is refused.
fn test_fastc_directory_build_refuses_a_generic_call_that_names_a_generic_type_alone() {
	$if !macos && !linux {
		return
	}
	helper := 'module helper\n\npub struct Bin[T] {\npub:\nv T\n}\n\npub struct Crate[T] {\npub:\nv T\n}\n\npub fn Crate.num() int {\nreturn 5\n}\n\npub struct Plain {\npub:\nv int\n}\n\npub fn packed[T](a T) string {\nx := Crate{v: a}\nreturn "\${x.v}"\n}\n'
	for i, row in [
		['x := Box{v: a}\nreturn "\${x.v}\${b}"', 'Box', 'w'],
		['return "\${Box{v: a}.v}\${b}"', 'Box', 'w'],
		['x := helper.Crate{v: a}\nreturn "\${x.v}\${b}"', 'Crate', 'w'],
		['x := Bin{v: a}\nreturn "\${x.v}\${b}"', 'Bin', 'w'],
		['return helper.packed(a) + "\${b}"', 'Crate', 'packed'],
		['x := helper.Plain{v: 7}\ny := Named{\nbox: 8\n}\nreturn "\${x.v}\${y.box}\${helper.Crate.num()}\${Box.num()}\${a}\${b}Box"',
			'', ''],
	] {
		build, program := generic_on_demand_build('alone_${i}', {
			'v.mod':           "Module { name: 'alone_${i}' }"
			'helper/helper.v': helper
			'main.v':          generic_on_demand_prelude.replace_once('module main', 'module main\n\nimport helper { Bin }') + '${generic_on_demand_boxes}\nfn Box.num() int {\nreturn 6\n}\n\nstruct Named {\nbox int\n}\n\nfn unused[T](a T) string {\nx := Box{v: a}\nreturn "\${x.v}"\n}\n\nfn w[A, B](a A, b B) string {\n${row[0]}\n}\n\nfn main() {\nz := add(1, 2)\nprintln(w(z, "x"))\n}\n'
		}, '')
		if row[1] == '' {
			assert build.exit_code == 0, build.output
			assert cmdexec.run(program, []).output.trim_space() == '78563xBox'
			continue
		}
		assert build.exit_code != 0, row[0]
		assert build.output.contains('cannot infer the type arguments of `${row[1]}` in `${row[2]}`; write them'), build.output
	}
}

// The functions of an imported module of the program get their copies too, those of V's library keep
// their untyped structs.
fn test_fastc_directory_build_makes_the_struct_copies_of_an_imported_generic() {
	$if !macos && !linux {
		return
	}
	for name in ['boxed', 'plain', 'stored'] {
		build, program := generic_on_demand_build('imported_${name}', {
			'v.mod':           "Module { name: 'imported_${name}' }"
			'store/store.v':   'module store\n\npub struct Crate[T] {\npub:\nv T\n}\n'
			'helper/helper.v': 'module helper\n\nimport store\n\nstruct Box[T] {\nv T\n}\n\npub fn boxed[T](a T) string {\nx := Box[T]{v: a}\nreturn "\${x.v}"\n}\n\npub fn plain[T](a T) string {\nreturn "\${a}"\n}\n\npub fn stored[T](a T) string {\nx := store.Crate[T]{v: a}\nreturn "\${x.v}"\n}\n'
			'main.v':          generic_on_demand_prelude.replace_once('module main', 'module main\n\nimport json2\nimport helper') + 'fn wrap[A, B](a A, b B) string {\nreturn helper.${name}(a) + "\${b}"\n}\n\nfn main() {\nz := add(1, 2)\nprintln(json2.encode({"k": 1}))\nprintln(wrap(z, "x"))\n}\n'
		}, '')
		assert build.exit_code == 0, build.output
		assert cmdexec.run(program, []).output.trim_space().split_into_lines() == [
			'{"k":1}',
			'3x',
		], name
	}
}

// No call in `main` needs its variables to be typed, but `two_in_one` has one that does.
fn test_fastc_directory_build_types_a_call_that_only_a_generic_function_has() {
	$if !macos && !linux {
		return
	}
	build, program := generic_on_demand_build('boxes_late', {
		'main.v': '${generic_on_demand_prelude}${generic_on_demand_boxes}${generic_on_demand_two_in_one}\nfn main() {\nz := add(1, 2)\nprintln(two_in_one(z))\nprintln(over_two[int, string](z, "x"))\n}\n'
	}, '')
	assert build.exit_code == 0, build.output
	run := cmdexec.run(program, [])
	assert run.exit_code == 0, run.output
	assert run.output.trim_space().split_into_lines() == ['3s', '3x']
}

// The parser also types the calls of a generic function with one type parameter.
fn test_fastc_directory_build_makes_the_struct_copies_of_a_call_with_one_type_parameter() {
	$if !macos && !linux {
		return
	}
	for i, row in [
		['println(own(z))', '3'],
		['println(helper.one(z))', '3'],
		['println(helper.one("s"))', 's'],
		['println(helper.one([4]))', '[4]'],
		['println(endless(z, 2))', 'its generic calls are nested too deeply'],
	] {
		build, program := generic_on_demand_build('one_parameter_${i}', {
			'v.mod':           "Module { name: 'one_parameter' }"
			'helper/helper.v': 'module helper\n\npub struct Box[T] {\npub:\nv T\n}\n\npub fn one[T](a T) string {\nx := Box[T]{v: a}\nreturn "\${x.v}"\n}\n'
			'main.v':          'module main\n\nimport helper\n\nstruct Own[T] {\nv T\n}\n\nfn own[T](a T) string {\nx := Own[T]{v: a}\nreturn "\${x.v}"\n}\n\nfn endless[T](a T, n int) string {\nif n == 0 {\nreturn "end"\n}\nreturn endless(Own[T]{v: a}, n - 1)\n}\n\nfn add(a int, b int) int {\nreturn a + b\n}\n\nfn main() {\nz := add(1, 2)\n_ := helper.one(z)\n${row[0]}\n}\n'
		}, '')
		if row[0].contains('endless') {
			assert build.exit_code == 1, build.output
			assert build.output.contains(row[1]), build.output
			continue
		}
		assert build.exit_code == 0, build.output
		assert cmdexec.run(program, []).output.trim_space() == row[1], row[0]
	}
}

// The struct pass makes no copy of `Box[usize]`, as no value has that type, or of `Box[fn (T) T]`.
fn test_fastc_directory_build_keeps_an_instance_for_which_no_struct_copy_is_made() {
	$if !macos && !linux {
		return
	}
	for i, open_call in ['', 'println(both(z, "x"))\n'] {
		build, program := generic_on_demand_build('no_copy_${i}', {
			'main.v': '${generic_on_demand_prelude}${generic_on_demand_boxes}\nfn is_pattern[T](a T) bool {\n\$if T is Box[usize] {\nreturn true\n} \$else {\nreturn false\n}\n}\n\nfn both_kinds[T](a T) string {\nx := Box[T]{v: a}\nif is_pattern(a) {\nreturn "pattern"\n}\n\$if T is Box[isize] {\nreturn "pattern"\n}\nreturn "\${x.v}"\n}\n\nfn main() {\nz := add(1, 2)\nprintln(is_pattern(z))\nprintln(both_kinds(z))\n${open_call}}\n'
		}, '')
		if open_call != '' {
			assert build.exit_code == 1, build.output
			assert build.output.contains('fastc cannot make the copies of generic structs that `is_pattern` names'), build.output
			continue
		}
		assert build.exit_code == 0, build.output
		assert cmdexec.run(program, []).output.trim_space().split_into_lines() == [
			'false',
			'3',
		]
	}
}

// `Box[?T]` gets a copy, `Box[fn (T) T]` does not.
fn test_fastc_directory_build_takes_options_and_functions_in_a_generic_struct() {
	$if !macos && !linux {
		return
	}
	build, program := generic_on_demand_build('option_and_function', {
		'main.v': '${generic_on_demand_prelude}${generic_on_demand_boxes}\nfn same[T](a T) T {\nreturn a\n}\n\nfn held[T](a T) int {\nx := Box[fn (T) T]{v: same[T]}\n_ := x\nreturn 4\n}\n\nfn option[T](a T) int {\nx := Box[?T]{v: a}\nreturn x.v or { 9 }\n}\n\nfn main() {\nz := add(1, 2)\nprintln(held(z))\nprintln(option(z))\n}\n'
	}, '')
	assert build.exit_code == 0, build.output
	assert cmdexec.run(program, []).output.trim_space().split_into_lines() == ['4', '3']
}

// A program can itself be in V's library, as the tests of its modules are.
fn test_fastc_asks_for_the_struct_copies_of_a_program_in_the_library() {
	prefs := &pref.Preferences{
		vroot: 'root'
	}
	path := os.join_path('root', 'vlib', 'helper', 'helper.v')
	for needs_types in [true, false] {
		source := FastcGenericMethodSource{
			name:        'boxed'
			path:        path
			needs_types: needs_types
		}
		mut g := Parser{
			prefs: prefs
			s:     scanner.new_scanner(prefs, .normal)
		}
		g.request_struct_copies(source, 'Box[int]', 'Box')!
		assert g.copy_requests.map(it.instance) == if needs_types {
			['Box[int]']
		} else {
			[]string{}
		}
	}
}

// In a program where the call scan types every other call, such a call runs untyped.
fn test_fastc_directory_build_runs_an_untyped_call_of_an_imported_generic() {
	$if !macos && !linux {
		return
	}
	build, program := generic_on_demand_build('imported_runs', {
		'v.mod':           "Module { name: 'imported_runs' }"
		'helper/helper.v': 'module helper\n\npub fn first[T, U](a []T, f fn (T, T) U) int {\nreturn a.len\n}\n'
		'main.v':          'module main\n\nimport helper\n\nfn add(a int, b int) int {\nreturn a + b\n}\n\nfn main() {\nprintln(helper.first([1, 2], add))\n}\n'
	}, '')
	assert build.exit_code == 0, build.output
	assert cmdexec.run(program, []).output.trim_space() == '2'
}

fn test_fastc_asks_for_a_struct_copy_once_in_each_module() {
	prefs := &pref.Preferences{
		vroot: 'root'
	}
	for module_name, requests in {
		'helper': 0
		'other':  1
	} {
		mut g := Parser{
			prefs:              prefs
			s:                  scanner.new_scanner(prefs, .normal)
			read_copy_requests: {
				'helper.Box[int]': true
			}
		}
		g.request_struct_copies(FastcGenericMethodSource{
			name:        'boxed'
			module_name: module_name
			path:        os.join_path('project', 'boxed.v')
		}, 'Box[int]', 'Box')!
		assert g.copy_requests.len == requests, module_name
	}
}

// The call of `inner` has a type only in the copy of `outer`.
fn test_fastc_monomorphizes_the_calls_in_a_new_copy() {
	prefs := pref.new_preferences()
	sources, left_call := fastc_monomorphize_functions([
		FastcSourceFile{
			path:   'main.v'
			source: 'module main\n\nfn inner[T](a T) T {\n\treturn a\n}\n\nfn outer[T](a T) T {\n\treturn inner(a)\n}\n\nfn main() {\n\tprintln(outer(3))\n}\n'
			header: FastcSourceHeader{
				module_name: 'main'
			}
		},
	], prefs)!
	assert sources[0].source.contains('fn outer_mono_int(a int) int')
	assert sources[0].source.contains('fn inner_mono_int(a int) int'), sources[0].source
	assert left_call == ''
}

fn test_fastc_marks_the_generics_whose_calls_need_types() {
	prefs := &pref.Preferences{
		vroot:      'root'
		building_v: true
	}
	paths := {
		'main':    os.join_path('root', 'vlib', 'program', 'main.v')
		'library': os.join_path('root', 'vlib', 'library', 'library.v')
		'helper':  os.join_path('project', 'helper', 'helper.v')
	}
	mut sources := []FastcSourceFile{}
	mut generics := map[string]FastcGenericMethodSource{}
	for module_name, path in paths {
		sources << FastcSourceFile{
			path:   path
			header: FastcSourceHeader{
				module_name: module_name
			}
		}
		generics[module_name] = FastcGenericMethodSource{
			module_name: module_name
			path:        path
		}
	}
	fastc_mark_generics(mut generics, sources, prefs)
	assert generics['main'].needs_types
	assert !generics['library'].needs_types
	assert generics['helper'].needs_types
}

fn test_fastc_types_no_call_of_the_library_by_its_variables() {
	prefs := &pref.Preferences{
		vroot: 'root'
	}
	arguments := '3, "x")'
	mut s := scanner.new_scanner(prefs, .normal)
	s.init(token.File.unindexed('main.v', arguments.len), arguments)
	for path, needs_types in {
		os.join_path('root', 'vlib', 'helper', 'helper.v'): false
		os.join_path('root', 'vlib', 'program', 'main.v'):  true
		os.join_path('project', 'helper', 'helper.v'):      false
	} {
		g := Parser{
			prefs: prefs
			s:     s
		}
		concrete := g.infer_mono_type_arguments(FastcGenericMethodSource{
			name:          'join'
			path:          path
			type_param:    'A,B'
			params_source: '(a A, b B)'
			needs_types:   needs_types
		}, FastcFunctionSignature{
			parameter_types: flat.TypeTextList{
				ids: [flat.source_type_voidptr, flat.source_type_voidptr]
			}
		}, u32(0), s)
		expected := if path.contains('helper') && path.contains('vlib') {
			u32(0)
		} else {
			flat.source_type_id('int,string')
		}
		assert concrete == expected, path
	}
}

// A constant or a field default in a `$if` outside functions is refused as anywhere else.
fn test_fastc_directory_build_refuses_an_untyped_generic_call_in_a_top_level_comptime_if() {
	$if !macos && !linux {
		return
	}
	for i, declaration in ['const text = both(start, 1)', 'struct Text {\ntext string = both(start, 1)\n}'] {
		build, _ := generic_on_demand_build('refused_comptime_${i}', {
			'main.v': '${generic_on_demand_prelude}\nconst start = 5\n\nfn before() int {\nreturn 1\n}\n\n\$if macos || linux {\n${declaration}\n}\n\nfn main() {\nprintln(before())\n}\n'
		}, '')
		assert build.exit_code != 0, declaration
		assert build.output.contains('cannot infer generic type arguments for `both`'), build.output
	}
}

// The parser also types the calls of a generic function with several type parameters that an imported
// module of the program declares.
fn test_fastc_directory_build_types_the_calls_of_an_imported_generic() {
	$if !macos && !linux {
		return
	}
	for i, row in [
		['println(helper.join(z, "x"))', '3x'],
		['println(helper.join(3, "x"))', '3x'],
		['println(helper.join(add(1, 2), "x"))', '3x'],
		['println(outer(z, "x"))', '3x'],
		['println(both(z, "x"))\nprintln(helper.join(z, "y"))', '3x|3y'],
	] {
		build, program := generic_on_demand_build('imported_calls_${i}', {
			'v.mod':           "Module { name: 'imported_calls' }"
			'helper/helper.v': 'module helper\n\npub fn join[A, B](a A, b B) string {\nreturn "\${a}\${b}"\n}\n'
			'main.v':          generic_on_demand_prelude.replace_once('module main', 'module main\n\nimport helper') + 'fn outer[A, B](a A, b B) string {\nreturn helper.join(a, b)\n}\n\nfn main() {\nz := add(1, 2)\n_ := z\n${row[0]}\n}\n'
		}, '')
		assert build.exit_code == 0, build.output
		assert cmdexec.run(program, []).output.trim_space().split_into_lines() == row[1].split('|'), row[0]
	}
}

// The parser knows no type for these arguments. The calls could print an address.
fn test_fastc_directory_build_refuses_an_untyped_call_of_an_imported_generic() {
	$if !macos && !linux {
		return
	}
	for i, call in ['join(add, "x")', 'first([1, 2], add)'] {
		build, _ := generic_on_demand_build('imported_untyped_${i}', {
			'v.mod':           "Module { name: 'imported_untyped' }"
			'helper/helper.v': 'module helper\n\npub fn join[A, B](a A, b B) string {\nreturn "\${a}\${b}"\n}\n\npub fn first[T, U](a []T, f fn (T, T) U) int {\nreturn a.len\n}\n'
			'main.v':          generic_on_demand_prelude.replace_once('module main', 'module main\n\nimport helper') + 'fn main() {\nz := add(1, 2)\nprintln(both(z, "x"))\nprintln(helper.${call})\n}\n'
			// The open call is not in the last file.
			'other.v':         'module main\n\nfn other() int {\nreturn 1\n}\n'
		}, '')
		assert build.exit_code == 1, build.output
		name := call.all_before('(')
		assert build.output.contains('cannot infer generic type arguments for `${name}`'), build.output
	}
}

// In a test build the tested module is the program's own, its other files included.
fn test_fastc_test_build_types_generic_calls_of_the_tested_module() {
	$if !macos && !linux {
		return
	}
	module_source := generic_on_demand_prelude.replace('module main', 'module tested')
	for name, argument in {
		'module_typed':   'z'
		'module_refused': 'add'
	} {
		build, program := generic_on_demand_build(name, {
			'v.mod':         "Module { name: 'tested' }"
			'tested.v':      '${module_source}\nfn show() string {\nz := add(1, 2)\nreturn both(${argument}, "x") + z.str()\n}\n'
			'tested_test.v': 'module tested\n\nfn test_show() {\nassert show() == "3x3"\n}\n'
		}, 'tested_test.v')
		if argument == 'add' {
			assert build.exit_code != 0, build.output
			assert build.output.contains('cannot infer generic type arguments for `both`'), build.output
			continue
		}
		assert build.exit_code == 0, build.output
		run := cmdexec.run(program, [])
		assert run.exit_code == 0, run.output
	}
}

fn test_fastc_call_scan_hands_over_only_calls_untyped_by_a_variable() {
	both := 'fn both[A, B](a A, b B) string { return "" }\n'
	for building_v in [true, false] {
		for source, handed_over in {
			both + 'fn main() { both(z, 1) }\n':                                                          true
			both + 'fn main() { both(1, z) }\n':                                                          true
			both + 'fn main() { both(y, z) }\n':                                                          true
			both + 'fn run(mut f Foo) { both(mut f, mut z) }\n':                                          true
			both + 'fn main() { both(Foo{a: [1, 2]}, z) }\n':                                             true
			both + 'fn main() { both(z, f(1, 2)) }\n':                                                    false
			both + 'fn main() { both(z.x, 1) }\n':                                                        false
			both + 'fn main() { both(1 + number(), z) }\n':                                               false
			both + 'fn main() { both([1], z) }\n':                                                        false
			both + 'fn main() { both(\nz,\n1\n) }\n':                                                     true
			both + 'fn main() { both(\n1,\nz\n) }\n':                                                     true
			both + 'fn main() { both(1, z;) }\n':                                                         false
			both + 'fn main() { both(z, f(\n1\n)\n) }\n':                                                 false
			both + 'fn main() { both(z) }\n':                                                             false
			both + 'fn main() { both(y':                                                                  false
			both + 'fn main() { both((y':                                                                 false
			both + 'const answer = both(number(), 2)\n':                                                  false
			both + 'fn C.f()\nconst answer = both(z, 2)\n':                                               false
			both + 'fn C.f()\nstruct Foo {\na string = both(z, 2)\n}\n':                                  false
			both + 'fn C.f()\nunion Foo {\na string = both(z, 2)\n}\n':                                   false
			both + 'fn C.f()\nenum Foo {\na = both(z, 2).len\n}\n':                                       false
			both + 'fn C.f()\n__global answer = both(z, 2)\n':                                            false
			both + 'const answer = fn () string { return both(z, 2) }\n':                                 false
			both + 'const answers = [fn () string { return both(z, 2) }]\n':                              false
			both + 'fn C.f()\n\$if macos {\nconst answer = both(z, 2)\n}\n':                              false
			both + 'fn C.f()\n\$if macos {\n\$if x64 {\npub const answer = both(z, 2)\n}\n}\n':           false
			both + 'fn C.f()\n\$if windows {\nfn C.g()\n} \$else {\nconst answer = both(z, 2)\n}\n':      false
			both + 'fn C.f()\n\$if macos {\nstruct Foo {\na string = both(z, 2)\n}\n}\n':                 false
			both + 'fn C.f()\n\$if macos {\nunion Foo {\na string = both(z, 2)\n}\n}\n':                  false
			both + 'fn C.f()\n\$if macos {\nenum Foo {\na = both(z, 2).len\n}\n}\n':                      false
			both + 'fn C.f()\n\$if macos {\n__global answer = both(z, 2)\n}\n':                           false
			both + '\$if macos {\nconst answer = 1\n}\nfn main() { both(z, 2) }\n':                       true
			both + 'fn C.f()\n\$if macos {\nfn run() { both(z, 2) }\n}\n':                                true
			both + 'fn main() { \$if Foo is \$struct { both(z, 2) } }\n':                                 true
			both + 'fn main() { \$if Foo is \$enum { g() } \$else { both(z, 2) } }\n':                    true
			both + 'fn main() { f = fn () { g() }\nboth(z, 2) }\n':                                       true
			both + 'pub fn run() { both(z, 2) }\n':                                                       true
			'fn main() { both(z, 2) }\n' + both:                                                          true
			both + 'struct Foo {}\nfn (f Foo) run() { if true { both(z, 2) } }\n':                        true
			both + 'fn main() { f := fn () { g() }\nboth(z, 2) }\n':                                      true
			'fn both[A, B](n int, b B) int { return n }\n' +
				'fn main() { both(y, z) }\n':            false
			'fn both[A, B](a []A, b B) int { return 1 }\n' +
				'fn main() { both(y, z) }\n':            false
			'fn both[A, B](n int, a A, b B) int { return n }\n' +
				'fn main() { both(f(3), y, z) }\n': true
		} {
			mut prefs := pref.new_preferences()
			prefs.building_v = building_v
			mut by_name := map[string]FastcGenericFn{}
			for generic in fastc_scan_generic_fns(source, 'scan.v', prefs, 0) {
				by_name[generic.name] = generic
			}
			scan := fastc_scan_generic_calls_of_file([
				FastcSourceFile{
					path:   'scan.v'
					source: source
				},
			], prefs, 0, by_name)
			if handed_over && building_v {
				assert scan.error_message == '', source
				assert scan.unresolvable['both'], source
			} else {
				assert scan.error_message.contains('cannot infer generic type arguments for `both`'), source
			}
		}
	}
}

// With `-d ownership` the scanner reads the lifetime `'a`, which is the start of a string without it.
fn test_fastc_generic_type_keys_finds_a_type_after_a_lifetime() {
	mut prefs := pref.new_preferences()
	prefs.backend = 'fastc'
	prefs.user_defines = ['ownership']
	keys := fastc_generic_type_keys([
		FastcSourceFile{
			path:   'main.v'
			source: "module main\n\nstruct Held['a, T] {\n\tv T\n}\n\nstruct Box[T] {\n\tv T\n}\n"
			header: FastcSourceHeader{
				module_name: 'main'
			}
		},
	], prefs)
	assert flat.source_type_id(fastc_type_key('main', 'Box')) in keys
}
