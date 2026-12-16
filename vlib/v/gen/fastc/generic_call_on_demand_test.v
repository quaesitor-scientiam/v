module fastc

import os
import v.cmdexec
import v.pref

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
	// So does the call of a generic in an imported module.
	'println(helper.apply([1, 2], plus_one))\nz := add(1, 2)\nprintln(helper.keep(z, "i"))':                               [
		'2',
		'9',
	]
	// The untyped copy of a generic that uses a field or method of `T` is no C.
	'mut f := Foo{num: 4}\nz := add(1, 2)\nbump(mut f, z)\nvia(mut f)\nprintln(f.num)':                                    [
		'8',
	]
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

// The call scan does not read the calls of an imported generic function: they stay untyped.
fn test_fastc_directory_build_leaves_the_calls_of_an_imported_generic() {
	$if !macos && !linux {
		return
	}
	folder := os.join_path(generic_on_demand_root, 'imported')
	os.mkdir_all(os.join_path(folder, 'helper')) or { panic(err) }
	os.write_file(os.join_path(folder, 'v.mod'), "Module { name: 'imported' }") or { panic(err) }
	os.write_file(os.join_path(folder, 'helper', 'helper.v'), generic_on_demand_helper) or { panic(err) }
	os.write_file(os.join_path(folder, 'main.v'), generic_on_demand_prelude.replace_once('module main', 'module main\n\nimport helper') + 'fn main() {\nz := add(1, 2)\nprintln(both(z, "x"))\nprintln(helper.keep(z, "i"))\nprintln(helper.keep[int, string](z, "i"))\n}\n') or { panic(err) }
	source := os.join_path(folder, 'out.c')
	build := cmdexec.run_in_merged_with_env(@VEXE, ['-b', 'fastc', '-gc', 'none', '-o', source,
		folder], '', {
		'VFLAGS':  ''
		'VOSARGS': ''
	})
	assert build.exit_code == 0, build.output
	c_source := os.read_file(source) or { panic(err) }
	assert c_source.contains('both_mono_int_string('), 'both'
	assert !c_source.contains('keep_mono'), 'keep'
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
