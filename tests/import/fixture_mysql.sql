-- The database that tests/import/dialects_my.roc imports on MySQL (03 R412 to
-- R414): the package's forms of an identity (AUTO_INCREMENT), a Bool (a
-- TINYINT with its check), a nullable U8 (a SMALLINT with its named check
-- and no NOT NULL, F-15j2.1), each scalar
-- type of the type map, two inline enums, `Dec` and a `Sql.Numeric` of
-- `numeric(30, 2)`, a key's VARCHAR(255), literal defaults, a foreign key
-- with CASCADE and its index; then the forms of 0.0.6: a VARCHAR(40) and a
-- VARCHAR(12), a `Mysql.u128` (a DECIMAL(39, 0) with its named check), an
-- INT identity and a CHAR(36) key whose default is UUID(); then what the
-- package does not write: a unique key and an index of other names, an
-- index of an expression and a check of a table.
CREATE TABLE `people` (`id` BIGINT AUTO_INCREMENT NOT NULL, `active` TINYINT NOT NULL DEFAULT (TRUE) CONSTRAINT `people_active_check` CHECK (`active` IN (0, 1)), `email` VARCHAR(255) COLLATE utf8mb4_0900_bin NOT NULL, `name` VARCHAR(40) COLLATE utf8mb4_0900_bin NOT NULL, `mood` ENUM('Calm','Happy','Sad') NOT NULL, `state` ENUM('todo','in_progress'), `balance` DECIMAL(30, 2) NOT NULL, `big` DECIMAL(39, 18), `f32` FLOAT NOT NULL, `f64` DOUBLE, `key` CHAR(36) COLLATE ascii_bin, `photo` LONGBLOB, `nick` VARCHAR(12) COLLATE utf8mb4_0900_bin, `wallet` DECIMAL(39, 0) CONSTRAINT `people_wallet_check` CHECK (`wallet` BETWEEN 0 AND 340282366920938463463374607431768211455), `day` DATE, `clock` TIME(6), `stamp` DATETIME(6), `small` SMALLINT, `n` INT NOT NULL DEFAULT (-1), `level` SMALLINT CONSTRAINT `people_level_check` CHECK (`level` BETWEEN 0 AND 255), `title` LONGTEXT COLLATE utf8mb4_0900_bin NOT NULL DEFAULT ('untitled'), PRIMARY KEY (`id`), CONSTRAINT `people_email_key` UNIQUE (`email`), CONSTRAINT `people_named` CHECK ((`title` <> ''))) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin;
CREATE TABLE `notes` (`person` BIGINT NOT NULL, `seq` INT NOT NULL, `body` LONGTEXT COLLATE utf8mb4_0900_bin NOT NULL, PRIMARY KEY (`person`, `seq`), INDEX `notes_person_fkey` (`person`), CONSTRAINT `notes_person_fkey` FOREIGN KEY (`person`) REFERENCES `people` (`id`) ON DELETE CASCADE ON UPDATE NO ACTION) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin;
CREATE TABLE `badges` (`id` INT AUTO_INCREMENT NOT NULL, `label` LONGTEXT COLLATE utf8mb4_0900_bin NOT NULL, PRIMARY KEY (`id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin;
CREATE TABLE `devices` (`id` CHAR(36) COLLATE ascii_bin NOT NULL DEFAULT (UUID()), `secret` CHAR(36) COLLATE ascii_bin NOT NULL DEFAULT (UUID()), `label` LONGTEXT COLLATE utf8mb4_0900_bin, PRIMARY KEY (`id`)) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_bin;
CREATE INDEX `people_name_idx` ON `people` (`name`);
CREATE INDEX `people_lower_idx` ON `people` ((lower(`email`)));
