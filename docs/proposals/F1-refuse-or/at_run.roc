# The program runs the translator: `label` is known only at run time, so the
# call cannot run while the compiler runs. `roc check` passes, and the
# program crashes when it reaches the refusal.
import Calc

at_run : Str -> Str
at_run = |label| Calc.to_sql(label, |x| x.sqrt())

main! = |args| {
	label = if (args.len() > 1) "many" else "one"
	echo!("before\n")
	echo!("${at_run(label)}\n")
	echo!("after\n")
	Ok({})
}
