#!/usr/bin/env python3
"""Writes a build-budget program (05 §14). Usage: gen_budget.py static|dynamic|one N OUT.roc PACKAGE

  static   N prepared queries through the package (PACKAGE is the path of
           src/main.roc), cycling eight shapes (join, aggregate, EXISTS
           subquery, window, left join, CTE: the shapes of 05's `sb_400.roc`,
           04's generator, on `Sql` since Phase 2; since Phase 5 also an
           update with RETURNING and an upsert of a captured row), each with a
           captured value.
  dynamic  N dynamic queries through the package (Phase 6), built at run time
           from Clause and Order values, cycling four shapes (optional
           clauses; a left-joined clause plus a sort key with a run-time
           direction and a limit; a fold over a list of clause values; a
           two-capture keyset clause with a page total), with the joined base
           written inline in each chain (05 §14.2, 03 Q3): the shapes of 05's
           `dyni_400.roc`. The database has a plugin whose transform walks
           every statement with `Ast.map_selects` at run time (08 §7).
  one      One statement rendered at run time through the package (`Sql.from_ast`
           over a value read from the arguments), so the renderer is in the
           binary: the cost of the renderer itself (08 §7). N is ignored.

`main!` prints each query's SQL, so the budget script can check that every
query rendered.
"""
import sys

def header_static(package):
    return [
        'app [] { sql: "%s" }' % package, '',
        'import sql.Sql', 'import sql.Postgres', '',
        'Pg : Postgres.Db({})', '',
        'User : { id : I64, name : Str, dept : Str, salary : I64, bio ?: Str, manager ?: I64 }', '',
        'Post : { id : I64, author : I64, title : Str, score : I64, note ?: Str }', '',
        'Big : { author : I64, total : I64 }', '',
        'users : Sql.Table(Pg, User, User)', 'users = Sql.table("users")', '',
        'posts : Sql.Table(Pg, Post, Post)', 'posts = Sql.table("posts")', '',
        'big : Sql.Table(Pg, Big, Big)', 'big = Sql.table("big")', '',
        '## A row the program has only when it runs: its insert is a template that',
        '## the run fills (12 F-5.2), with no renderer in the binary.',
        'new_post : I64 -> Post', 'new_post = |n| { id: n, author: 1, title: "t", score: n }', '',
        'show : Str, Sql.Prepared(Pg, out) -> Str',
        'show = |label, p| match p.to_sql() {',
        '\tOk(steps) => "#${label}\\nSQL\\t${Str.join_with(steps.map(|s| s.sql), \"; \")}\\nPARAMS\\t${Str.inspect(p.inputs())}\\n"',
        '\tErr(e) => "#${label}\\nRENDER-ERROR ${Str.inspect(e)}\\n"',
        '}', '',
    ]


STATIC_SHAPES = [
    ('I64 -> Sql.Prepared(Pg, List({ name : Str, title : Str }))',
     lambda i: f'Sql.from(users).join(posts, |u, p| p.author == u.id).filter(|(_, p)| p.score > min + {i}).select(|(u, p)| {{ name: u.name, title: p.title }}).order_by(|r| r.title, Asc).limit(10).ready()'),
    ('I64 -> Sql.Prepared(Pg, List({ dept : Str, n : U64, total : I64 }))',
     lambda i: f'Sql.from(users).filter(|u| u.salary > min + {i}).group_by(|u| u.dept).aggregate(|d, rows| {{ dept: d, n: rows.len(), total: rows.map(|r| r.salary).sum() }}).filter(|r| r.total > {i}).ready()'),
    ('I64 -> Sql.Prepared(Pg, List({ name : Str }))',
     lambda i: f'Sql.from(users).filter_with(|s, u| posts.rows(s).any(|p| p.author == u.id and p.score > min + {i})).select(|u| {{ name: u.name }}).ready()'),
    ('I64 -> Sql.Prepared(Pg, List({ name : Str, r : I64, n : I64 }))',
     lambda i: f'Sql.from(users).select_w(|w, _s, u| {{\n\t\to = Sql.over(w).partition(u.dept).order_desc(u.salary + {i})\n\t\t{{ name: u.name, r: Sql.rank(w, o), n: Sql.row_number(w, o) }}\n\t}}).ready()'),
    ('I64 -> Sql.Prepared(Pg, List({ name : Str, title : Try(Str, [Null]) }))',
     lambda i: f'Sql.from(users).left_join(posts, |u, p| p.author == u.id and p.score > min + {i}).select(|(u, p)| {{ name: u.name, title: p.map_ok(|x| x.title) }}).ready()'),
    ('I64 -> Sql.Prepared(Pg, List(Big))',
     lambda i: f'Sql.with_cte(big, Sql.from(posts).filter(|p| p.score > min + {i}).group_by(|p| p.author).aggregate(|a, rows| {{ author: a, total: rows.map(|r| r.score).sum() }})).then_from(big).filter(|b| b.total > {i}).ready()'),
    # Writes (Phase 5): an update with a patch, and an upsert of a captured row.
    ('I64 -> Sql.Prepared(Pg, List({ id : I64 }))',
     lambda i: f'Sql.update(posts, |p| p.score > min + {i}, |p| {{ ..p, score: p.score + {i} }}).returning(|p| {{ id: p.id }}).ready()'),
    ('I64 -> Sql.Prepared(Pg, Sql.Written)',
     lambda i: f'Sql.insert(posts, new_post(min + {i})).on_conflict(|p| p.id, |old, new| {{ ..old, score: old.score + new.score + {i} }}).ready()'),
]


def static(n, package):
    lines = header_static(package)
    for i in range(n):
        ty, body = STATIC_SHAPES[i % len(STATIC_SHAPES)]
        lines += [f'q{i} : {ty}', f'q{i} = |min| {body(i)}', '']
    lines += ['main! = |args| {', '\tn = args.len().to_i64_wrap()']
    lines += [f'\techo!(show("q{i}", q{i}(n)))' for i in range(n)]
    lines += ['\tOk({})', '}', '']
    return '\n'.join(lines)


def one(package):
    """The one-statement run-time app of 08 §7 (.tmp/p1/one/main.roc)."""
    return '\n'.join([
        'app [] { sql: "%s" }' % package, '',
        'import sql.Ast', 'import sql.Sql', 'import sql.Postgres', '',
        'Pg : Postgres.Db({})', '',
        'stmt : I64 -> Ast.Stmt',
        'stmt = |n| Select({ ..Ast.select, outputs: [{ alias: "id", value: Column({ source: "t1", name: "id" }) }], source: Ok(Table({ schema: "", name: "t", alias: "t1" })), filter: Ok(Compare({ op: MaybeEq, left: Column({ source: "t1", name: "a" }), right: Literal(Int(n.to_i128())) })) })', '',
        'render : Ast.Stmt -> Sql.Prepared(Pg, {})',
        'render = |s| Sql.from_ast(s, |_| Err(NotFound))', '',
        'main! = |args| {',
        '\tmatch render(stmt(args.len().to_i64_wrap())).to_sql() {',
        '\t\tOk(steps) => echo!("SQL\\t${Str.join_with(steps.map(|x| x.sql), "; ")}")',
        '\t\tErr(_) => echo!("RENDER-ERROR")',
        '\t}',
        '\tOk({})',
        '}', '',
    ])


def header_dynamic(package):
    """The dynamic program's database: PostgreSQL with a plugin whose
    transform walks every statement with `Ast.map_selects` (08 §7). A dynamic
    statement runs its transforms when the program runs, so the walker is in
    the binary."""
    return [
        'app [] { sql: "%s" }' % package, '',
        'import sql.Ast', 'import sql.Dialect', 'import sql.Sql', 'import sql.Postgres', '',
        'App :: {}.{', '\tsql_config : {} -> Sql.Config', '\tsql_config = |{}| app_config', '}', '',
        'app_config : Sql.Config', 'app_config = Postgres.config([tenancy])', '',
        '## Every read of `users` gets `tenant_id = <the run-time value tenant>` (05 §7.5).',
        'tenancy : Dialect.Plugin',
        'tenancy = { ..Dialect.plugin("tenancy", "tenancy"), extras: [{ name: "tenant", ty: BigInt }], transforms: [|_context, s| Ast.map_selects(s, scoped)] }', '',
        'scoped : Ast.Scope, Ast.Select -> Ast.Select',
        'scoped = |scope, q| match q.source {',
        '\tOk(Table(t)) if t.name == "users" and !scope.ctes.contains(t.name) => {',
        '\t\ttest = Compare({ op: Eq, left: Column({ source: t.alias, name: "tenant_id" }), right: Extra({ name: "tenant", ty: BigInt }) })',
        '\t\t{ ..q, filter: match q.filter {', '\t\t\tOk(f) => Ok(And([f, test]))', '\t\t\tErr(_) => Ok(test)', '\t\t} }',
        '\t}',
        '\t_ => q',
        '}', '',
        'Pg : Sql.Db(App, Postgres.Caps({ tenancy : {} }))', '',
        'User : { id : I64, name : Str, dept : Str, salary : I64, bio ?: Str, manager ?: I64 }', '',
        'Post : { id : I64, author : I64, title : Str, score : I64, note ?: Str }', '',
        'users : Sql.Table(Pg, User, User)', 'users = Sql.table("users")', '',
        'posts : Sql.Table(Pg, Post, Post)', 'posts = Sql.table("posts")', '',
        'show : Str, Sql.Prepared(Pg, out) -> Str',
        'show = |label, p| match p.to_sql() {',
        '\tOk(steps) => "#${label}\\nSQL\\t${Str.join_with(steps.map(|s| s.sql), \"; \")}\\n"',
        '\tErr(e) => "#${label}\\nRENDER-ERROR ${Str.inspect(e)}\\n"',
        '}', '',
    ]


JOINED = 'Sql.from(users).left_join(posts, |u, p| p.author == u.id)'


def dynamic_query(i):
    """Four shapes (05 §14.1): optional clauses; a left-joined clause and a
    sort key with a run-time direction, a limit; a fold over a list of clause
    values; a two-capture keyset clause with a page total. The joined base is
    written inline in each chain (03 Q3)."""
    k = i % 4
    if k == 0:
        return [f'c{i} : I64 -> Sql.Clause(Pg, User)', f'c{i} = |m| users.clause(|u| u.salary > m + {i})',
                f'd{i} : Str -> Sql.Clause(Pg, User)', f'd{i} = |t| users.clause(|u| u.dept == t and u.name != "{i}")',
                f'q{i} = |m, t, _ms| {{', '\tb = users.dynamic()', f'\tb1 = if m > 0 b.filter(c{i}(m)) else b', f'\t(if t != "" b1.filter(d{i}(t)) else b1).ready()', '}']
    if k == 1:
        return [f'c{i} : I64 -> Sql.Clause(Pg, (User, Try(Post, [Null])))', f'c{i} = |m| {JOINED}.clause(|(_, p)| (p.map_ok(|x| x.score) ?? 0) >= m + {i})',
                f'o{i} : Sql.Order(Pg, (User, Try(Post, [Null])))', f'o{i} = {JOINED}.order(|(u, _)| u.salary + {i})',
                f'q{i} = |m, t, _ms| {{', f'\tb = {JOINED}.dynamic()', f'\tb1 = if m > 0 b.filter(c{i}(m)) else b', f'\tb1.order(o{i}, if t == "" Asc else Desc).limit(10).ready()', '}']
    if k == 2:
        return [f'c{i} : I64 -> Sql.Clause(Pg, User)', f'c{i} = |m| users.clause(|u| u.salary != m * {i})',
                f'q{i} = |_m, _t, ms| ms.fold(users.dynamic(), |q, m| q.filter(c{i}(m))).ready()']
    return [f'c{i} : I64, I64 -> Sql.Clause(Pg, User)', f'c{i} = |sal, id| users.clause(|u| u.salary < sal or (u.salary == sal and u.id > id + {i}))',
            f'q{i} = |m, _t, _ms| (if m > 0 users.dynamic().filter(c{i}(m, m)) else users.dynamic()).limit(20).ready_paged()']


def dynamic(n, package):
    lines = header_dynamic(package)
    for i in range(n):
        lines += dynamic_query(i) + ['']
    lines += ['main! = |args| {', '\tn = args.len().to_i64_wrap()', '\ts = if n > 1 "a" else ""', '\tns = [n, n + 1]']
    lines += [f'\techo!(show("q{i}", q{i}(n, s, ns)))' for i in range(n)]
    lines += ['\tOk({})', '}', '']
    return '\n'.join(lines)


def main():
    if len(sys.argv) != 5 or sys.argv[1] not in ('static', 'dynamic', 'one'):
        print(__doc__, file=sys.stderr)
        return 2
    n = int(sys.argv[2])
    kind, package = sys.argv[1], sys.argv[4]
    text = static(n, package) if kind == 'static' else one(package) if kind == 'one' else dynamic(n, package)
    with open(sys.argv[3], 'w') as f:
        f.write(text)
    return 0


if __name__ == '__main__':
    sys.exit(main())
