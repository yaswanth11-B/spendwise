CREATE TYPE "ImportBatchStatus" AS ENUM ('PREVIEWED', 'COMPLETED');
CREATE TYPE "RecurrenceFrequency" AS ENUM ('WEEKLY', 'MONTHLY', 'YEARLY');

ALTER TABLE "Transaction"
ADD COLUMN "externalId" TEXT,
ADD COLUMN "importBatchId" TEXT,
ADD COLUMN "importRow" INTEGER;

CREATE UNIQUE INDEX "Transaction_userId_externalId_key"
ON "Transaction"("userId", "externalId");

CREATE UNIQUE INDEX "Transaction_importBatchId_importRow_key"
ON "Transaction"("importBatchId", "importRow");

CREATE TABLE "ImportBatch" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "fileHash" TEXT NOT NULL,
    "status" "ImportBatchStatus" NOT NULL DEFAULT 'PREVIEWED',
    "rows" JSONB NOT NULL,
    "totalRows" INTEGER NOT NULL,
    "validRows" INTEGER NOT NULL DEFAULT 0,
    "invalidRows" INTEGER NOT NULL DEFAULT 0,
    "imported" INTEGER NOT NULL DEFAULT 0,
    "skipped" INTEGER NOT NULL DEFAULT 0,
    "failed" INTEGER NOT NULL DEFAULT 0,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "completedAt" TIMESTAMP(3),

    CONSTRAINT "ImportBatch_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "ImportBatch_userId_fileHash_key"
ON "ImportBatch"("userId", "fileHash");

CREATE UNIQUE INDEX "ImportBatch_id_userId_key"
ON "ImportBatch"("id", "userId");

CREATE INDEX "ImportBatch_userId_createdAt_idx"
ON "ImportBatch"("userId", "createdAt");

CREATE TABLE "RecurringExpense" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "categoryId" TEXT NOT NULL,
    "description" TEXT NOT NULL,
    "amount" DECIMAL(12,2) NOT NULL,
    "frequency" "RecurrenceFrequency" NOT NULL,
    "startDate" DATE NOT NULL,
    "nextDueDate" DATE NOT NULL,
    "endDate" DATE,
    "isActive" BOOLEAN NOT NULL DEFAULT true,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "RecurringExpense_pkey" PRIMARY KEY ("id")
);

CREATE INDEX "RecurringExpense_userId_isActive_nextDueDate_idx"
ON "RecurringExpense"("userId", "isActive", "nextDueDate");

ALTER TABLE "ImportBatch"
ADD CONSTRAINT "ImportBatch_userId_fkey"
FOREIGN KEY ("userId") REFERENCES "User"("id")
ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "Transaction"
ADD CONSTRAINT "Transaction_importBatchId_fkey"
FOREIGN KEY ("importBatchId") REFERENCES "ImportBatch"("id")
ON DELETE SET NULL ON UPDATE CASCADE;

ALTER TABLE "RecurringExpense"
ADD CONSTRAINT "RecurringExpense_userId_fkey"
FOREIGN KEY ("userId") REFERENCES "User"("id")
ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "RecurringExpense"
ADD CONSTRAINT "RecurringExpense_categoryId_userId_fkey"
FOREIGN KEY ("categoryId", "userId") REFERENCES "Category"("id", "userId")
ON DELETE CASCADE ON UPDATE CASCADE;
