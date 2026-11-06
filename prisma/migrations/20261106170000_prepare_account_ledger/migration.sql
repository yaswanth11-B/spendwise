-- Additive ledger preparation. This migration is intentionally NOT applied.
-- Existing account balances and transaction account attribution remain NULL.

CREATE TYPE "TransactionKind" AS ENUM (
  'PERSON_TO_PERSON',
  'MERCHANT_POS',
  'ONLINE_PAYMENT',
  'ATM_WITHDRAWAL',
  'CASH_DEPOSIT',
  'BANK_CHARGE',
  'INTEREST',
  'BILL_PAYMENT',
  'SUBSCRIPTION',
  'INVESTMENT',
  'OTHER'
);

ALTER TABLE "FinancialAccount"
  ADD COLUMN "openingBalance" DECIMAL(12,2),
  ADD COLUMN "openingBalanceDate" TIMESTAMPTZ(3);

ALTER TABLE "Transaction"
  ADD COLUMN "transactionKind" "TransactionKind",
  ADD COLUMN "accountId" TEXT,
  ADD COLUMN "currency" VARCHAR(3),
  ADD COLUMN "manualOverrideAt" TIMESTAMPTZ(3),
  ADD COLUMN "manualOverrideFields" TEXT[] NOT NULL DEFAULT ARRAY[]::TEXT[];

ALTER TABLE "Transaction"
  ADD CONSTRAINT "Transaction_accountId_userId_fkey"
  FOREIGN KEY ("accountId", "userId")
  REFERENCES "FinancialAccount"("id", "userId")
  ON DELETE RESTRICT ON UPDATE CASCADE;

CREATE INDEX "Transaction_accountId_userId_date_idx"
  ON "Transaction"("accountId", "userId", "date");
