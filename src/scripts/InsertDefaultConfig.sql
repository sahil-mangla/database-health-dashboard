-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-11
-- Description: Idempotent data seeding script for dbo.HealthConfig table.
--              Inserts or updates the default thresholds for the monitoring engine.
--
-- Purpose:     Seeds baseline monitoring configurations (defragmentation, disk space, and deadlocks).
-- Inputs:      None (Self-contained execution script).
-- Outputs:     Upserted rows inside dbo.HealthConfig.
-- Dependencies: dbo.HealthConfig table.
--
-- Compatibility: SQL Server 2016 (13.x) and later.
-- =======================================================================================

SET NOCOUNT ON;

-- Use MERGE statement to make this script idempotent and safe for repeated runs.
MERGE dbo.HealthConfig AS Target
USING (
    VALUES
    (
        N'FragmentationThreshold', 
        N'30', 
        N'Critical index fragmentation percentage threshold. Values greater than or equal to this are flagged as Critical.'
    ),
    (
        N'WarningFragmentationThreshold', 
        N'10', 
        N'Warning index fragmentation percentage threshold. Values greater than or equal to this (and below Critical) are flagged as Warning.'
    ),
    (
        N'MinimumPageCount', 
        N'1000', 
        N'Minimum pages required for an index to be evaluated for fragmentation. Filters out small/noise indexes.'
    ),
    (
        N'LogUsageThreshold', 
        N'80', 
        N'Transaction log usage percent threshold above which log size alerts trigger.'
    ),
    (
        N'StorageWarningThresholdPercent', 
        N'80', 
        N'Warning database data file space usage percentage. Values greater than or equal to this (and below Critical) are flagged as Warning.'
    ),
    (
        N'StorageCriticalThresholdPercent', 
        N'90', 
        N'Critical database data file space usage percentage. Values greater than or equal to this are flagged as Critical.'
    ),
    (
        N'LogCriticalThresholdPercent', 
        N'90', 
        N'Critical database log file space usage percentage. Values greater than or equal to this are flagged as Critical.'
    ),
    (
        N'DeadlockThreshold', 
        N'1', 
        N'The threshold count for deadlocks occurred within a monitoring interval before triggering alerts.'
    ),
    (
        N'HealthScoreCritical', 
        N'60', 
        N'Database health score threshold below which database status is marked Critical.'
    ),
    (
        N'HealthScoreWarning', 
        N'80', 
        N'Database health score threshold below which database status is marked Warning (and above Critical).'
    )
) AS Source (ConfigKey, ConfigValue, Description)
ON Target.ConfigKey = Source.ConfigKey
WHEN MATCHED AND (Target.ConfigValue <> Source.ConfigValue OR Target.Description <> Source.Description) THEN
    UPDATE SET 
        Target.ConfigValue = Source.ConfigValue,
        Target.Description = Source.Description
        -- Note: trg_HealthConfig_UpdateTimestamp trigger will automatically update LastUpdated
WHEN NOT MATCHED THEN
    INSERT (ConfigKey, ConfigValue, Description)
    VALUES (Source.ConfigKey, Source.ConfigValue, Source.Description);

PRINT 'HealthConfig data seed executed successfully.';
GO
