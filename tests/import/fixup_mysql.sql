-- What a person does after `import` on MySQL (tests/import/dialects_my.roc):
-- make the database agree with the items the module lists as not written.
ALTER TABLE `people` MODIFY `name` VARCHAR(255) COLLATE utf8mb4_0900_bin NOT NULL;
ALTER TABLE `people` RENAME INDEX `people_email_key` TO `people_email_unique`;
ALTER TABLE `people` RENAME INDEX `people_name_idx` TO `people_name_index`;
ALTER TABLE `people` DROP INDEX `people_lower_idx`;
ALTER TABLE `people` DROP CHECK `people_named`;
