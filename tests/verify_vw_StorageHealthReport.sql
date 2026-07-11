-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-12
-- Description: Verification script for the Storage Health Monitoring module.
--              Validates the vw_StorageHealthReport view against active database files,
--              seeds config data if missing, and verifies that updating threshold configs 
--              dynamically changes the Severity and Recommendations.
--
-- Purpose:     Validates database storage file health monitoring views and threshold configurations.
-- Inputs:      None (Self-contained execution script).
-- Outputs:     Messages and query output tables proving capacity metric tracking.
-- Dependencies: dbo.HealthConfig, dbo.vw_StorageHealthReport.
--
-- Compatibility: SQL Server 2016 (13.x) and later.
-- =======================================================================================

SET NOCOUNT ON;

-- 1. Ensure Configuration Table exists and has defaults
PRINT '--- Verification Step 1: Check Configuration Existence ---';
IF OBJECT_ID('dbo.HealthConfig', 'U') IS NULL
BEGIN
    PRINT '[ERROR] HealthConfig table does not exist. Please run src/tables/HealthConfig.sql first.';
END
ELSE
BEGIN
    PRINT '[INFO] HealthConfig table exists. Seeding defaults...';
    -- Execute default seeding if not already run
    EXEC('
    MERGE dbo.HealthConfig AS Target
    USING (
        VALUES
        (N''StorageWarningThresholdPercent'', N''80'', N''Warning database data file space usage percentage.''),
        (N''StorageCriticalThresholdPercent'', N''90'', N''Critical database data file space usage percentage.''),
        (N''LogCriticalThresholdPercent'', N''90'', N''Critical database log file space usage percentage.'')
    ) AS Source (ConfigKey, ConfigValue, Description)
    ON Target.ConfigKey = Source.ConfigKey
    WHEN NOT MATCHED THEN
        INSERT (ConfigKey, ConfigValue, Description)
        VALUES (Source.ConfigKey, Source.ConfigValue, Source.Description);
    ');
END
GO

-- 2. Query Storage Health Report with Default Configuration (e.g., 80% / 90%)
PRINT '';
PRINT '--- Verification Step 2: Querying Storage Health Report with Default Config ---';
SELECT 
    DatabaseName,
    LogicalFileName,
    FileType,
    CurrentSizeMB,
    UsedSpaceMB,
    FreeSpaceMB,
    CAST((UsedSpaceMB * 100.0 / NULLIF(CurrentSizeMB, 0)) AS DECIMAL(18, 2)) AS CalculatedUsedPercent,
    GrowthSetting,
    MaxSize,
    AutoGrowthEnabled,
    Severity,
    Recommendation,
    GeneratedCommand
FROM dbo.vw_StorageHealthReport;
GO

-- 3. Store the original configurations in temp variables or a temp table to allow restoring them later
IF OBJECT_ID('tempdb..#OriginalConfig', 'U') IS NOT NULL
    DROP TABLE #OriginalConfig;

SELECT ConfigKey, ConfigValue 
INTO #OriginalConfig
FROM dbo.HealthConfig
WHERE ConfigKey IN ('StorageWarningThresholdPercent', 'StorageCriticalThresholdPercent', 'LogUsageThreshold', 'LogCriticalThresholdPercent');
GO

-- 4. Test Dynamic Severity Changes by setting thresholds very low (e.g., Warning=0%, Critical=1%)
-- This forces all files (which have used space > 1MB) to trigger Warning or Critical.
PRINT '';
PRINT '--- Verification Step 3: Simulating Low Threshold Alerts (Dynamic Changes) ---';
PRINT 'Updating thresholds to StorageWarning=0.1% and StorageCritical=1.0% to force alert evaluation...';
UPDATE dbo.HealthConfig SET ConfigValue = '0.1' WHERE ConfigKey = 'StorageWarningThresholdPercent';
UPDATE dbo.HealthConfig SET ConfigValue = '1.0' WHERE ConfigKey = 'StorageCriticalThresholdPercent';
UPDATE dbo.HealthConfig SET ConfigValue = '0.1' WHERE ConfigKey = 'LogUsageThreshold';
UPDATE dbo.HealthConfig SET ConfigValue = '1.0' WHERE ConfigKey = 'LogCriticalThresholdPercent';
GO

-- 5. Query the view again to prove severity and recommendation changes
PRINT '';
PRINT '--- Verification Step 4: Querying Storage Health Report with Aggressive Config ---';
SELECT 
    LogicalFileName,
    FileType,
    CurrentSizeMB,
    UsedSpaceMB,
    CAST((UsedSpaceMB * 100.0 / NULLIF(CurrentSizeMB, 0)) AS DECIMAL(18, 2)) AS CalculatedUsedPercent,
    Severity,
    Recommendation,
    GeneratedCommand
FROM dbo.vw_StorageHealthReport;
GO

-- 6. Restore Configuration to original values
PRINT '';
PRINT '--- Verification Step 5: Restoring Original Config Values ---';
UPDATE hc
SET hc.ConfigValue = oc.ConfigValue
FROM dbo.HealthConfig hc
INNER JOIN #OriginalConfig oc ON hc.ConfigKey = oc.ConfigKey;

PRINT 'Restored thresholds successfully.';
DROP TABLE #OriginalConfig;
GO

PRINT '--- Verification Script Executed Successfully ---';
GO
