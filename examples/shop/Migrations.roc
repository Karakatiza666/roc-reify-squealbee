import sql.Sql
import "db/schema.sql" as snapshot_text : Str
import "db/migrations/0001_init.sql" as m_0001_init : Str
import "db/migrations/0002_stock_and_barcodes.sql" as m_0002_stock_and_barcodes : Str

## The migration files of the shop app and its snapshot, shared by
## `migrate.roc` (which writes them) and `server.roc` (which applies them at
## start). After `migrate.roc -- plan`, add the new file here twice: as an
## `import` and in `files`.
Migrations :: [].{

	## The snapshot: the DDL text of the schema that the files make.
	snapshot : Str
	snapshot = snapshot_text

	## The files, in order.
	files : List((Str, Str))
	files = [
		("0001_init", m_0001_init),
		("0002_stock_and_barcodes", m_0002_stock_and_barcodes),
	]

	## The files, parsed. An error names a file that is not a migration.
	all : Try(List(Sql.Migration), Sql.Error)
	all = Migrations.files.map_try(|(name, text)| Sql.migration(name, text))
}
