CREATE TYPE "TransactionType" AS ENUM ('INCOME', 'EXPENSE');

ALTER TABLE "Transaction"
ADD COLUMN "type" "TransactionType" NOT NULL DEFAULT 'EXPENSE';

CREATE TABLE "Budget" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "categoryId" TEXT NOT NULL,
    "monthStart" DATE NOT NULL,
    "limit" DECIMAL(12,2) NOT NULL,
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "Budget_pkey" PRIMARY KEY ("id")
);

CREATE UNIQUE INDEX "Budget_userId_categoryId_monthStart_key"
ON "Budget"("userId", "categoryId", "monthStart");

CREATE INDEX "Budget_userId_monthStart_idx"
ON "Budget"("userId", "monthStart");

ALTER TABLE "Budget"
ADD CONSTRAINT "Budget_userId_fkey"
FOREIGN KEY ("userId") REFERENCES "User"("id")
ON DELETE CASCADE ON UPDATE CASCADE;

ALTER TABLE "Budget"
ADD CONSTRAINT "Budget_categoryId_userId_fkey"
FOREIGN KEY ("categoryId", "userId") REFERENCES "Category"("id", "userId")
ON DELETE CASCADE ON UPDATE CASCADE;
