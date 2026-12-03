-- What a person does after `import` on SQL Server (tests/import/dialects_ms.roc):
-- make the database agree with the items the module lists as not written.
DROP INDEX [people_name_idx] ON [people];
DROP INDEX [people_name_desc] ON [people];
ALTER TABLE [people] ALTER COLUMN [name] NVARCHAR(450) COLLATE Latin1_General_100_BIN2 NOT NULL;
CREATE INDEX [people_name_index] ON [people] ([name]);
EXEC sp_rename N'people_email_key', N'people_email_unique', N'OBJECT';
ALTER TABLE [people] DROP CONSTRAINT [people_named];
