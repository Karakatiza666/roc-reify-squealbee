-- reify-sql migration 0002_tags_and_refs dialect sqlite from e806d2be2e83053264239cef591e58ea92ab27078278210dc8390ab22689832f
CREATE TABLE "tags" ("task" INTEGER NOT NULL, "label" TEXT NOT NULL, PRIMARY KEY ("task", "label"), CONSTRAINT "tags_task_fkey" FOREIGN KEY ("task") REFERENCES "tasks" ("id") ON DELETE CASCADE ON UPDATE NO ACTION) STRICT;
ALTER TABLE "tasks" ADD COLUMN "ref" TEXT;
-- reify: commit
CREATE UNIQUE INDEX "tasks_ref_unique" ON "tasks" ("ref");
CREATE INDEX "tasks_project_done_index" ON "tasks" ("project", "done");
