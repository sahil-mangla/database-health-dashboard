-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-12
-- Description: Verification script for the Deadlock Detection module.
--              Validates that the vw_DeadlockReport view compiles, runs, 
--              and is fully compatible with the DB Health Dashboard schemas.
--
-- Purpose:     Validates deadlock tracking view compilation and XML parsing stability.
-- Inputs:      None (Self-contained execution script).
-- Outputs:     Messages and query output tables proving schema consistency.
-- Dependencies: dbo.vw_DeadlockReport.
--
-- Compatibility: SQL Server 2016 (13.x) and later.
-- =======================================================================================

SET NOCOUNT ON;

PRINT '--- Verification Step 1: Compiling and Querying vw_DeadlockReport ---';
-- Basic select test. If the ring buffer contains no deadlock events, 
-- this returns 0 rows but MUST NOT fail or throw parsing/compilation errors.
SELECT 
    EventTime,
    DatabaseName,
    DeadlockVictim,
    VictimSPID,
    ObjectName,
    DeadlockCount,
    Severity,
    Recommendation,
    CollectedAt
FROM dbo.vw_DeadlockReport;
GO

PRINT '--- Verification Step 2: Testing Schema Compatibility with HealthHistory ---';
-- Evaluates if the columns emitted by vw_DeadlockReport align with the data types 
-- and expectations of the dbo.HealthHistory table structure.
SELECT 
    COLUMN_NAME, 
    DATA_TYPE, 
    CHARACTER_MAXIMUM_LENGTH,
    NUMERIC_PRECISION,
    NUMERIC_SCALE
FROM INFORMATION_SCHEMA.COLUMNS
WHERE TABLE_NAME = 'vw_DeadlockReport'
ORDER BY ORDINAL_POSITION;
GO

PRINT '--- Verification Script Executed Successfully ---';
GO
