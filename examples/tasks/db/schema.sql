CREATE TABLE "projects" ("id" INTEGER PRIMARY KEY, "name" TEXT NOT NULL, CONSTRAINT "projects_name_unique" UNIQUE ("name")) STRICT;
CREATE TABLE "tasks" ("id" INTEGER PRIMARY KEY, "done" INTEGER NOT NULL DEFAULT (0) CHECK ("done" IN (0, 1)), "due" TEXT, "priority" INTEGER NOT NULL DEFAULT (0) CHECK ("priority" BETWEEN -2147483648 AND 2147483647), "project" INTEGER NOT NULL, "ref" TEXT, "title" TEXT NOT NULL, CONSTRAINT "tasks_project_fkey" FOREIGN KEY ("project") REFERENCES "projects" ("id") ON DELETE CASCADE ON UPDATE NO ACTION, CONSTRAINT "tasks_priority_range" CHECK (((0 <= "priority") AND ("priority" <= 3)))) STRICT;
CREATE TABLE "tags" ("task" INTEGER NOT NULL, "label" TEXT NOT NULL, PRIMARY KEY ("task", "label"), CONSTRAINT "tags_task_fkey" FOREIGN KEY ("task") REFERENCES "tasks" ("id") ON DELETE CASCADE ON UPDATE NO ACTION) STRICT;
CREATE UNIQUE INDEX "tasks_ref_unique" ON "tasks" ("ref");
CREATE INDEX "tasks_project_done_index" ON "tasks" ("project", "done");
