## The structured query AST. Plain data: no functions, so it can be compared,
## hashed, printed, transformed and stored as a compile-time constant.
Ast :: {}.{
	Stmt := [
		Select(Ast.Select),
		Compound({ op : [Union, UnionAll, Intersect, IntersectAll, Except, ExceptAll], left : Ast.Stmt, right : Ast.Stmt, order_by : List(Ast.Ordering), limit : Try(Ast.Expr, [None]), offset : Try(Ast.Expr, [None]) }),
		Insert(Ast.Insert),
		Update(Ast.Update),
		Delete(Ast.Delete),
		Ddl(Ast.Ddl),
		Ext(Ast.ExtNode),
	].{
		is_eq : _
	}

	Select : {
		ctes : List(Ast.Cte),
		distinct : [All, Distinct, DistinctOn(List(Ast.Expr))],
		outputs : List({ alias : Str, value : Ast.Expr }),
		source : Try(Ast.Source, [None]),
		filter : Try(Ast.Expr, [None]),
		group_by : List(Ast.Expr),
		having : Try(Ast.Expr, [None]),
		order_by : List(Ast.Ordering),
		limit : Try(Ast.Expr, [None]),
		offset : Try(Ast.Expr, [None]),
		windows : List({ name : Str, spec : Ast.WindowSpec }),
		locks : List(Ast.ExtNode),
	}

	Cte : { name : Str, columns : List(Str), recursive : Bool, body : Ast.Stmt }

	Ordering : { key : Ast.Expr, direction : [Asc, Desc], nulls : [Default, First, Last] }

	Source := [
		Table({ name : Str, alias : Str }),
		Derived({ body : Ast.Stmt, alias : Str, lateral : Bool }),
		Join({ kind : [Inner, Left, Right, Full, Cross], left : Ast.Source, right : Ast.Source, on : [On(Ast.Expr), Using(List(Str)), Natural, NoCondition] }),
		Ext(Ast.ExtNode),
	].{
		is_eq : _
	}

	Insert : {
		ctes : List(Ast.Cte),
		table : Str,
		columns : List(Str),
		rows : [Values(List(List(Ast.Cell))), Query(Ast.Stmt), DefaultValues],
		conflict : Try(Ast.Conflict, [None]),
		returning : List({ alias : Str, value : Ast.Expr }),
	}

	## One value of a written row. `Default` is the SQL keyword, or an omitted
	## column on a dialect that has no such keyword in `VALUES`.
	Cell : [Value(Ast.Expr), Default]

	Conflict : {
		target : List(Str),
		action : [Nothing, Set(List({ column : Str, value : Ast.Expr }))],
		filter : Try(Ast.Expr, [None]),
	}

	Update : {
		ctes : List(Ast.Cte),
		table : Str,
		alias : Str,
		set : List({ column : Str, value : Ast.Expr }),
		filter : Try(Ast.Expr, [None]),
		returning : List({ alias : Str, value : Ast.Expr }),
	}

	Delete : {
		ctes : List(Ast.Cte),
		table : Str,
		alias : Str,
		filter : Try(Ast.Expr, [None]),
		returning : List({ alias : Str, value : Ast.Expr }),
	}

	Expr := [
		Column({ source : Str, name : Str }),
		RowRef({ alias : Str, table : Str }),
		Slot({ at : U64, ty : Ast.SqlType }),
		Extra({ name : Str, ty : Ast.SqlType }),
		Literal(Ast.Literal),
		Not(Ast.Expr),
		And(List(Ast.Expr)),
		Or(List(Ast.Expr)),
		Compare({ op : [Eq, Ne, Lt, Le, Gt, Ge, Same, NotSame, MaybeEq], left : Ast.Expr, right : Ast.Expr }),
		Arith({ op : [Add, Sub, Mul, Div, Rem], left : Ast.Expr, right : Ast.Expr }),
		IsNull(Ast.Expr),
		Coalesce(List(Ast.Expr)),
		Case({ arms : List({ test : Ast.Expr, value : Ast.Expr }), otherwise : Try(Ast.Expr, [None]) }),
		Call({ name : Str, args : List(Ast.Expr), distinct : Bool }),
		Aggregate({ name : Str, args : List(Ast.Expr), distinct : Bool, filter : Try(Ast.Expr, [None]) }),
		Window({ call : Ast.Expr, over : Ast.WindowSpec }),
		Cast({ value : Ast.Expr, to : Ast.SqlType }),
		InList({ value : Ast.Expr, items : List(Ast.Expr) }),
		InSlot({ value : Ast.Expr, at : U64, item : Ast.SqlType }),
		InQuery({ value : Ast.Expr, body : Ast.Stmt }),
		Exists(Ast.Stmt),
		Scalar(Ast.Stmt),
		Ext(Ast.ExtNode),
	].{
		is_eq : _
	}

	WindowSpec : { base : Try(Str, [None]), partition : List(Ast.Expr), order_by : List(Ast.Ordering), frame : Try(Ast.Frame, [None]) }

	Frame : { units : [Rows, Range, Groups], start : Ast.Bound, end : Ast.Bound, exclude : [NoOthers, CurrentRow, Group, Ties] }

	Bound : [UnboundedPreceding, Preceding(Ast.Expr), Current, Following(Ast.Expr), UnboundedFollowing]

	Literal : [Null, Bool(Bool), Int(I128), Dec(Dec), Float(F64), Text(Str), Bytes(List(U8))]

	SqlType := [
		Boolean,
		SmallInt,
		Integer,
		BigInt,
		Real,
		Double,
		Numeric({ precision : U16, scale : U16 }),
		Text,
		Varchar(U32),
		Bytes,
		Date,
		Time,
		Timestamp,
		TimestampTz,
		Uuid,
		Json,
		Jsonb,
		ArrayOf(Ast.SqlType),
		Named(Str),
	].{
		is_eq : _
	}

	## A node a plugin owns. It is data, so a transform can walk `args` without
	## knowing the plugin.
	ExtNode : { plugin : Str, name : Str, args : List(Ast.Expr), attrs : List({ key : Str, value : Str }) }

	Ddl := [
		CreateTable({ name : Str, if_absent : Bool, columns : List(Ast.ColumnDef), constraints : List(Ast.TableConstraint) }),
		DropTable({ name : Str, if_present : Bool }),
		AddColumn({ table : Str, column : Ast.ColumnDef }),
		DropColumn({ table : Str, column : Str }),
		RenameColumn({ table : Str, from : Str, to : Str }),
		CreateIndex({ name : Str, table : Str, unique : Bool, keys : List(Ast.Expr), filter : Try(Ast.Expr, [None]) }),
		DropIndex({ name : Str }),
		Ext(Ast.ExtNode),
	].{
		is_eq : _
	}

	ColumnDef : {
		name : Str,
		ty : Ast.SqlType,
		nullable : Bool,
		default : Try(Ast.Expr, [None]),
		generated : [No, Identity, Stored(Ast.Expr)],
	}

	TableConstraint : [
		PrimaryKey(List(Str)),
		Unique({ name : Str, columns : List(Str) }),
		Check({ name : Str, test : Ast.Expr }),
		ForeignKey({ name : Str, columns : List(Str), table : Str, ref_columns : List(Str), on_delete : Ast.RefAction, on_update : Ast.RefAction }),
	]

	RefAction : [NoAction, Restrict, Cascade, SetNull, SetDefault]
}
