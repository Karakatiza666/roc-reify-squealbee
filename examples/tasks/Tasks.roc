import sql.Sql
import sql.Sqlite

## The schema and the statements of the tasks app (SQLite on basic-cli):
## projects, their tasks, and labels on tasks. `cli.roc` runs the statements,
## `migrate.roc` plans and applies the migration files from `schema`.
##
## The row types are the columns. `?:` is a nullable column: a task may have
## no due date and no reference to an outside tracker. Each key names its
## row (`Sql.Key(Tasks.Task)`), so a project's id is never a task's. Each table's
## definition adds its keys, defaults, checks, foreign keys and indexes as
## lambdas over the row.
##
## Each statement is translated to SQL while the compiler runs; the values it
## captures (`id`, `name`, ..) are bound parameters when the app runs.
Tasks :: [].{

	## The database type: SQLite (3.37 and newer) with no optional capability.
	Lite : Sqlite.Db({})

	Project := { id : Sql.Key(Tasks.Project), name : Str }.{
		parser_for : _
	}

	## `ref` is the key of the task in an outside tracker (an issue number):
	## most tasks have none, and no two tasks have the same one.
	Task := { id : Sql.Key(Tasks.Task), project : Sql.Key(Tasks.Project), title : Str, done : Bool, priority : I32, due ?: Sql.Date, ref ?: Str }.{
		parser_for : _
	}

	## A new task: the row less its key `id`, which the database makes, and
	## with `?:` on `done` and `priority`, which an insert may leave to their
	## defaults (`task_new`, `Def.insert_type`).
	NewTask : { project : Sql.Key(Tasks.Project), title : Str, done ?: Bool, priority ?: I32, due ?: Sql.Date, ref ?: Str }

	## A label on a task: the key is two columns, so the row is an alias.
	Tag : { task : Sql.Key(Tasks.Task), label : Str }

	## Every table, for `Sql.plan`, `Sql.check` and `verify!`.
	schema : List(Sql.Defined(Tasks.Lite))
	schema = [projects_def, tasks_def, tags_def]

	## The project's id, after an insert that does nothing when the name is taken.
	ensure_project : Str -> Sql.Prepared(Tasks.Lite, (Sql.Written, Try(Sql.Key(Tasks.Project), [NotFound])))
	ensure_project = |name|
		Sql.insert_new(projects, { name: name })
			.on_conflict_ignore(|p| p.name)
			.ready()
			.then(Sql.from(projects).filter(|p| p.name == name).select(|p| p.id).ready_one())

	## The id of a project.
	project_id : Str -> Sql.Prepared(Tasks.Lite, Try(Sql.Key(Tasks.Project), [NotFound]))
	project_id = |name| Sql.from(projects).filter(|p| p.name == name).select(|p| p.id).ready_one()

	## A new task; its id comes back from `RETURNING`.
	add_task : Tasks.NewTask -> Sql.Prepared(Tasks.Lite, Sql.Key(Tasks.Task))
	add_task = |task| task_new.insert(task).returning_one(|t| t.id).ready()

	## A task from an outside tracker: a new row, or, when a task has the same
	## `ref`, a new title and priority for it. An upsert on the `unique_index`.
	import_task : Tasks.NewTask -> Sql.Prepared(Tasks.Lite, Sql.Key(Tasks.Task))
	import_task = |task|
		task_new.insert(task)
			.on_conflict(|t| t.?ref, |old, new| { ..old, title: new.title })
			.returning_one(|t| t.id)
			.ready()

	## Labels on a task; a label that it has already is skipped.
	tag : Sql.Key(Tasks.Task), List(Str) -> Sql.Prepared(Tasks.Lite, Sql.Written)
	tag = |task, labels| Sql.insert_many(tags, labels.map(|label| { task, label })).on_conflict_ignore(|g| (g.task, g.label)).ready()

	## Marks an open task done, and gives its title; nothing when it is done already.
	finish : Sql.Key(Tasks.Task) -> Sql.Prepared(Tasks.Lite, List(Str))
	finish = |id| Sql.update(tasks, |t| t.id == id and !t.done, |t| { ..t, done: Bool.True }).returning(|t| t.title).ready()

	## The filters of `list`, each one optional.
	Filter : { project : Try(Sql.Key(Tasks.Project), [None]), open : Bool, due_by : Try(Sql.Date, [None]), title_has : Try(Str, [None]), sort : [Urgent, Due, Newest], page : U64 }

	page_size : U64
	page_size = 3

	## The page of tasks that the filters keep, and the number of all of them,
	## as a dynamic statement: each clause is there only when its filter is.
	list : Tasks.Filter -> Sql.Prepared(Tasks.Lite, Sql.Page(Tasks.Task))
	list = |f| {
		base = tasks.dynamic()
		by_project = match f.project {
			Ok(id) => base.filter(in_project(id))
			Err(_) => base
		}
		by_open = if (f.open) by_project.filter(still_open) else by_project
		by_due = match f.due_by {
			Ok(day) => by_open.filter(due_by(day))
			Err(_) => by_open
		}
		by_words = match f.title_has {
			Ok(text) => by_due.filter(titled(text))
			Err(_) => by_due
		}
		sorted = match f.sort {
			Urgent => by_words.order(by_priority, Desc).order(by_due_date, Asc)
			Due => by_words.order(by_due_date, Asc)
			Newest => by_words.order(by_id, Desc)
		}
		sorted.order(by_id, Asc).limit(Tasks.page_size).offset(f.page * Tasks.page_size).ready_paged()
	}

	## The tasks with a label.
	tagged : Str -> Sql.Prepared(Tasks.Lite, List(Tasks.Task))
	tagged = |label|
		Sql.from(tasks)
			.where_in(|t| t.id, Sql.from(tags).filter(|g| g.label == label).select(|g| g.task))
			.order_by(|t| t.id, Asc)
			.ready()

	## The most urgent open task of each project. SQLite has no `DISTINCT ON`
	## (a type error here), so: number the open tasks of each project with a
	## window function, then keep number 1.
	next_per_project : {} -> Sql.Prepared(Tasks.Lite, List({ project : Str, title : Str, priority : I32 }))
	next_per_project = |{}|
		Sql.from_query(
			Sql.from(tasks)
				.join(projects, |t, p| t.project == p.id)
				.filter(|(t, _)| !t.done)
				.select_w(
					|w, _s, (t, p)| {
						o = Sql.over(w).partition(t.project).order_desc(t.priority).order_asc(t.id)
						{ project: p.name, title: t.title, priority: t.priority, n: Sql.row_number(w, o) }
					},
				),
		)
			.filter(|r| r.n == 1)
			.order_by(|r| r.project, Asc)
			.select(|r| { project: r.project, title: r.title, priority: r.priority })
			.ready()

	## Open and done tasks of each project, with the projects in order.
	stats : {} -> Sql.Prepared(Tasks.Lite, List({ project : Str, open : U64, done : U64 }))
	stats = |{}|
		Sql.from(projects)
			.join(tasks, |p, t| t.project == p.id)
			.group_by(|(p, _)| p.name)
			.aggregate(|name, rows| { project: name, open: rows.keep_if(|(_, t)| !t.done).len(), done: rows.keep_if(|(_, t)| t.done).len() })
			.order_by(|r| r.project, Asc)
			.ready()

	## How many projects there are.
	project_count : Sql.Prepared(Tasks.Lite, U64)
	project_count = Sql.from(projects).totals(|rows| rows.len()).ready_value()
}

projects : Sql.Table(Tasks.Lite, Tasks.Project)
projects = Sql.table("projects")

tasks : Sql.Table(Tasks.Lite, Tasks.Task)
tasks = Sql.table("tasks")

task_new : Sql.Into(Tasks.Lite, Tasks.Task, Tasks.NewTask)
task_new = tasks.into()

tags : Sql.Table(Tasks.Lite, Tasks.Tag)
tags = Sql.table("tags")

projects_def = projects.define().identity(|p| p.id).unique(|p| p.name).done()

tasks_def =
	tasks.define()
		.identity(|t| t.id)
		.references(|t| t.project, projects, |p| p.id, Cascade)
		.default(|t| t.done, Bool.False)
		.default(|t| t.priority, 0)
		.check("tasks_priority_range", |t| t.priority >= 0 and t.priority <= 3)
		# Unique among the tasks that have a `ref`; many tasks have none.
		.unique_index(|t| t.?ref)
		.index(|t| (t.project, t.done))
		.insert_type(task_new)
		.done()

tags_def =
	tags.define()
		.primary_key(|g| (g.task, g.label))
		.references(|g| g.task, tasks, |t| t.id, Cascade)
		.done()

# The clauses and sort keys of `list`: each one is translated while the
# compiler runs. A clause that would capture a name bound by a `match`
# pattern takes it as an argument here instead.

in_project : Sql.Key(Tasks.Project) -> Sql.Clause(Tasks.Lite, Tasks.Task)
in_project = |id| tasks.clause(|t| t.project == id)

still_open : Sql.Clause(Tasks.Lite, Tasks.Task)
still_open = tasks.clause(|t| !t.done)

## Due on or before `day`; a task with no due date is not.
due_by : Sql.Date -> Sql.Clause(Tasks.Lite, Tasks.Task)
due_by = |day| tasks.clause(|t| is_due_by(t, day))

is_due_by : Tasks.Task, Sql.Date -> Bool
is_due_by = |t, day| match t.?due {
	Ok(d) => d <= day
	Err(_) => Bool.False
}

## A title with the text anywhere in it, case and all: `instr` on SQLite,
## never `LIKE`, so `%` and `_` are only themselves.
titled : Str -> Sql.Clause(Tasks.Lite, Tasks.Task)
titled = |text| tasks.clause(|t| t.title.contains(text))

by_priority : Sql.Order(Tasks.Lite, Tasks.Task)
by_priority = tasks.order(|t| t.priority)

## A nullable key: absent values come first when ascending, as in Roc, on
## every engine; so `Due` lists the tasks with no due date first.
by_due_date : Sql.Order(Tasks.Lite, Tasks.Task)
by_due_date = tasks.order(|t| t.?due)

by_id : Sql.Order(Tasks.Lite, Tasks.Task)
by_id = tasks.order(|t| t.id)

# The SQL that the compiler wrote, checked by `roc test`.
expect match Tasks.finish(Sql.Key.of(1)).to_sql() {
	Ok([step]) => step.sql == "UPDATE \"tasks\" AS \"t1\" SET \"done\" = 1 WHERE ((\"t1\".\"id\" = ?1) AND (NOT \"t1\".\"done\")) RETURNING \"title\" AS \"value\""
	_ => Bool.False
}
