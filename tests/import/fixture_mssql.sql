-- The database that tests/import/dialects_ms.roc imports on SQL Server (03
-- R412 to R414): the package's forms of an identity (a sequence and its
-- default), a Bool (BIT), a U8 (a SMALLINT with its check), each scalar
-- type of the type map, `Dec` and a `Sql.Numeric` of `numeric(30, 2)`, a
-- key's NVARCHAR(450), literal defaults, a foreign key with CASCADE, a
-- composite key and a table of the schema `app`; then what the package does
-- not write: a unique key and an index of other names, an index in
-- descending order and a check of a table. Of 0.0.6: an NVARCHAR(40) and an
-- NVARCHAR(12), an INT identity, a CHAR(36) key whose default is a new UUID,
-- and a BINARY(16) (`Mssql.u128`'s type, which is not told from any
-- other BINARY(16): it is written `Str`, with a note).
CREATE SEQUENCE [people_id_seq] AS BIGINT START WITH 1 INCREMENT BY 1;
CREATE TABLE [people] ([id] BIGINT NOT NULL CONSTRAINT [people_id_default] DEFAULT (NEXT VALUE FOR [people_id_seq]), [active] BIT NOT NULL CONSTRAINT [people_active_default] DEFAULT (1), [email] NVARCHAR(450) COLLATE Latin1_General_100_BIN2 NOT NULL, [name] NVARCHAR(40) COLLATE Latin1_General_100_BIN2 NOT NULL, [balance] DECIMAL(30, 2) NOT NULL, [big] DECIMAL(38, 18), [f32] REAL NOT NULL, [f64] FLOAT, [key] CHAR(36) COLLATE Latin1_General_100_BIN2, [photo] VARBINARY(MAX), [nick] NVARCHAR(12) COLLATE Latin1_General_100_BIN2, [wallet] BINARY(16), [day] DATE, [clock] TIME(6), [stamp] DATETIME2(6), [small] SMALLINT, [n] INT NOT NULL CONSTRAINT [people_n_default] DEFAULT (-1), [level] SMALLINT CONSTRAINT [people_level_check] CHECK ([level] BETWEEN 0 AND 255), [title] NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2 NOT NULL CONSTRAINT [people_title_default] DEFAULT (N'untitled' COLLATE Latin1_General_100_BIN2), CONSTRAINT [people_pkey] PRIMARY KEY ([id]), CONSTRAINT [people_email_key] UNIQUE ([email]), CONSTRAINT [people_named] CHECK ((NOT ([title] = N'' COLLATE Latin1_General_100_BIN2))));
CREATE TABLE [notes] ([person] BIGINT NOT NULL, [seq] INT NOT NULL, [body] NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2 NOT NULL, CONSTRAINT [notes_pkey] PRIMARY KEY ([person], [seq]), CONSTRAINT [notes_person_fkey] FOREIGN KEY ([person]) REFERENCES [people] ([id]) ON DELETE CASCADE ON UPDATE NO ACTION);
CREATE SEQUENCE [badges_id_seq] AS BIGINT START WITH 1 INCREMENT BY 1;
CREATE TABLE [badges] ([id] INT NOT NULL CONSTRAINT [badges_id_default] DEFAULT (NEXT VALUE FOR [badges_id_seq]), [label] NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2 NOT NULL, CONSTRAINT [badges_pkey] PRIMARY KEY ([id]));
CREATE TABLE [devices] ([id] CHAR(36) COLLATE Latin1_General_100_BIN2 NOT NULL CONSTRAINT [devices_id_default] DEFAULT (LOWER(CONVERT(CHAR(36), NEWID()))), [secret] CHAR(36) COLLATE Latin1_General_100_BIN2 NOT NULL CONSTRAINT [devices_secret_default] DEFAULT (LOWER(CONVERT(CHAR(36), NEWID()))), [label] NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2, CONSTRAINT [devices_pkey] PRIMARY KEY ([id]));
CREATE INDEX [people_name_idx] ON [people] ([name]);
CREATE INDEX [people_name_desc] ON [people] ([name] DESC);
EXEC(N'CREATE SCHEMA [app]');
CREATE TABLE [app].[tasks] ([owner] BIGINT NOT NULL, [seq] INT NOT NULL, [title] NVARCHAR(MAX) COLLATE Latin1_General_100_BIN2 NOT NULL CONSTRAINT [tasks_title_default] DEFAULT (N'untitled' COLLATE Latin1_General_100_BIN2), CONSTRAINT [tasks_pkey] PRIMARY KEY ([owner], [seq]), CONSTRAINT [tasks_owner_fkey] FOREIGN KEY ([owner]) REFERENCES [dbo].[people] ([id]) ON DELETE CASCADE ON UPDATE NO ACTION);
