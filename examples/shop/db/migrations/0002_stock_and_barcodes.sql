-- reify-sql migration 0002_stock_and_barcodes dialect postgres from 4ac23df6c76624822d251c612e1c9cf73775f4673a85069a1809212031eebdba
-- warning: the constraint `products_stock_positive` on `products` is new or changed: the migration fails when a row there breaks it
ALTER TABLE "products" ADD COLUMN "barcode" TEXT;
ALTER TABLE "products" ADD COLUMN "stock" BIGINT NOT NULL DEFAULT (0);
ALTER TABLE "products" ADD CONSTRAINT "products_stock_positive" CHECK ((0 <= "stock"));
-- reify: commit
CREATE UNIQUE INDEX "products_barcode_unique" ON "products" ("barcode");
CREATE INDEX "orders_customer_id_index" ON "orders" ("customer", "id");
