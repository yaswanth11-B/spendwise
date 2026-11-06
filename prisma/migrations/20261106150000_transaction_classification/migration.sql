CREATE TYPE "TransactionClassification" AS ENUM (
    'PAYMENT',
    'REFUND',
    'REVERSAL',
    'TRANSFER'
);

CREATE TYPE "FinancialAccountType" AS ENUM (
    'CASH',
    'CHECKING',
    'SAVINGS',
    'CREDIT',
    'INVESTMENT',
    'OTHER'
);

CREATE TYPE "TransferPurpose" AS ENUM (
    'PERSONAL',
    'BILL_SPLIT',
    'SAVINGS',
    'INVESTMENT',
    'DEBT_PAYMENT',
    'OTHER'
);

CREATE TABLE "FinancialAccount" (
    "id" TEXT NOT NULL,
    "userId" TEXT NOT NULL,
    "name" VARCHAR(80) NOT NULL,
    "accountType" "FinancialAccountType" NOT NULL DEFAULT 'OTHER',
    "createdAt" TIMESTAMP(3) NOT NULL DEFAULT CURRENT_TIMESTAMP,
    "updatedAt" TIMESTAMP(3) NOT NULL,

    CONSTRAINT "FinancialAccount_pkey" PRIMARY KEY ("id"),
    CONSTRAINT "FinancialAccount_userId_fkey"
        FOREIGN KEY ("userId") REFERENCES "User"("id")
        ON DELETE CASCADE ON UPDATE CASCADE
);

CREATE UNIQUE INDEX "FinancialAccount_id_userId_key"
    ON "FinancialAccount"("id", "userId");
CREATE UNIQUE INDEX "FinancialAccount_userId_name_key"
    ON "FinancialAccount"("userId", "name");
CREATE INDEX "FinancialAccount_userId_idx"
    ON "FinancialAccount"("userId");

ALTER TABLE "Transaction"
    ADD COLUMN "classification" "TransactionClassification" NOT NULL DEFAULT 'PAYMENT',
    ADD COLUMN "sourceReferenceHash" VARCHAR(64),
    ADD COLUMN "transferGroupId" VARCHAR(64),
    ADD COLUMN "reversalOfId" TEXT,
    ADD COLUMN "sourceAccountId" TEXT,
    ADD COLUMN "destinationAccountId" TEXT,
    ADD COLUMN "transferPurpose" "TransferPurpose";

ALTER TABLE "Transaction"
    ADD CONSTRAINT "Transaction_reversalOfId_userId_fkey"
    FOREIGN KEY ("reversalOfId", "userId")
    REFERENCES "Transaction"("id", "userId")
    ON DELETE RESTRICT ON UPDATE CASCADE;

ALTER TABLE "Transaction"
    ADD CONSTRAINT "Transaction_sourceAccountId_userId_fkey"
    FOREIGN KEY ("sourceAccountId", "userId")
    REFERENCES "FinancialAccount"("id", "userId")
    ON DELETE RESTRICT ON UPDATE CASCADE,
    ADD CONSTRAINT "Transaction_destinationAccountId_userId_fkey"
    FOREIGN KEY ("destinationAccountId", "userId")
    REFERENCES "FinancialAccount"("id", "userId")
    ON DELETE RESTRICT ON UPDATE CASCADE;

CREATE INDEX "Transaction_userId_classification_date_idx"
    ON "Transaction"("userId", "classification", "date");
CREATE INDEX "Transaction_userId_sourceReferenceHash_idx"
    ON "Transaction"("userId", "sourceReferenceHash");
CREATE INDEX "Transaction_userId_reversalOfId_reviewStatus_idx"
    ON "Transaction"("userId", "reversalOfId", "reviewStatus");
CREATE INDEX "Transaction_userId_transferGroupId_idx"
    ON "Transaction"("userId", "transferGroupId");
