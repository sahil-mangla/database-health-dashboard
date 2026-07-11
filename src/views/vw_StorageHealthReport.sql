SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-12
-- Description: Monitoring view that reports on database file storage health and autogrowth
--              status for both data (.mdf/.ndf) and transaction log (.ldf) files.
--              Serves as a core storage module for the Database Health Dashboard.
--
-- Purpose:     Provides real-time storage utilization, warning/critical severity states,
--              remediation command SQL generation, and dynamic capacity analysis.
-- Inputs:      dbo.HealthConfig (keys: StorageWarningThresholdPercent, StorageCriticalThresholdPercent, 
--              LogUsageThreshold, LogCriticalThresholdPercent).
-- Outputs:     Tabular database storage health data: DatabaseName, LogicalFileName, PhysicalFilePath,
--              FileType, CurrentSizeMB, UsedSpaceMB, FreeSpaceMB, GrowthSetting, GrowthType, MaxSize,
--              AutoGrowthEnabled, Severity, Recommendation, GeneratedCommand, CollectedAt.
-- Dependencies: sys.database_files, sys.master_files, FILEPROPERTY(), DATABASEPROPERTYEX(), dbo.HealthConfig.
--
-- Compatibility: SQL Server 2016 (13.x) and later (due to CREATE OR ALTER syntax).
-- =======================================================================================
CREATE OR ALTER VIEW dbo.vw_StorageHealthReport
AS
WITH Config AS (
    -- Pivots configuration keys to columns and applies fallback defaults in case config rows are missing.
    SELECT 
        ISNULL(MAX(CASE WHEN ConfigKey = 'StorageWarningThresholdPercent' THEN CAST(ConfigValue AS FLOAT) END), 80.0) AS StorageWarningThresholdPercent,
        ISNULL(MAX(CASE WHEN ConfigKey = 'StorageCriticalThresholdPercent' THEN CAST(ConfigValue AS FLOAT) END), 90.0) AS StorageCriticalThresholdPercent,
        ISNULL(MAX(CASE WHEN ConfigKey = 'LogUsageThreshold' THEN CAST(ConfigValue AS FLOAT) END), 80.0) AS LogWarningThresholdPercent,
        ISNULL(MAX(CASE WHEN ConfigKey = 'LogCriticalThresholdPercent' THEN CAST(ConfigValue AS FLOAT) END), 90.0) AS LogCriticalThresholdPercent
    FROM dbo.HealthConfig
),
FileRawMetrics AS (
    -- Gathers primary space usage statistics from both the local database_files catalog 
    -- and master_files to retrieve consistent physical size and configurations.
    SELECT 
        df.file_id,
        df.name AS LogicalFileName,
        df.physical_name AS PhysicalFilePath,
        df.type,
        CASE 
            WHEN df.type = 0 THEN 'ROWS' 
            WHEN df.type = 1 THEN 'LOG' 
            ELSE df.type_desc 
        END AS FileType,
        df.size * 8.0 / 1024.0 AS CurrentSizeMB,
        -- FILEPROPERTY SpaceUsed returns size in pages, multiply by 8 / 1024 to convert to MB
        ISNULL(CAST(FILEPROPERTY(df.name, 'SpaceUsed') AS INT), 0) * 8.0 / 1024.0 AS UsedSpaceMB,
        df.growth,
        df.is_percent_growth,
        df.max_size
    FROM sys.database_files AS df
    INNER JOIN sys.master_files AS mf 
        ON mf.database_id = DB_ID() 
        AND mf.file_id = df.file_id
),
FileMetrics AS (
    -- Computes derived sizes, percentages, capacity capping indicators, and growth descriptions.
    SELECT 
        m.file_id,
        m.LogicalFileName,
        m.PhysicalFilePath,
        m.type,
        m.FileType,
        CAST(m.CurrentSizeMB AS DECIMAL(18, 2)) AS CurrentSizeMB,
        CAST(m.UsedSpaceMB AS DECIMAL(18, 2)) AS UsedSpaceMB,
        CAST(m.CurrentSizeMB - m.UsedSpaceMB AS DECIMAL(18, 2)) AS FreeSpaceMB,
        CAST(m.UsedSpaceMB * 100.0 / NULLIF(m.CurrentSizeMB, 0) AS DECIMAL(18, 2)) AS UsedSpacePercent,
        CAST((m.CurrentSizeMB - m.UsedSpaceMB) * 100.0 / NULLIF(m.CurrentSizeMB, 0) AS DECIMAL(18, 2)) AS FreeSpacePercent,
        m.growth,
        m.is_percent_growth,
        m.max_size,
        CAST(CASE WHEN m.growth > 0 THEN 1 ELSE 0 END AS BIT) AS AutoGrowthEnabled,
        CASE 
            WHEN m.growth = 0 THEN 'Disabled'
            WHEN m.is_percent_growth = 1 THEN CAST(m.growth AS VARCHAR(10)) + '%'
            ELSE CAST(CAST(m.growth * 8.0 / 1024.0 AS DECIMAL(18, 2)) AS VARCHAR(20)) + ' MB'
        END AS GrowthSetting,
        CASE 
            WHEN m.growth = 0 THEN 'None'
            WHEN m.is_percent_growth = 1 THEN 'Percentage'
            ELSE 'MB'
        END AS GrowthType,
        CASE 
            WHEN m.max_size = -1 THEN 'Unlimited'
            WHEN m.max_size = 268435456 AND m.type = 1 THEN 'Unlimited (2 TB)'
            WHEN m.max_size = 0 THEN 'No Growth'
            ELSE CAST(CAST(m.max_size * 8.0 / 1024.0 AS DECIMAL(18, 2)) AS VARCHAR(20)) + ' MB'
        END AS MaxSize,
        -- IsCapped is 1 if autogrowth is disabled, or file has reached its configured max_size (within 0.1MB)
        CAST(
            CASE 
                WHEN m.growth = 0 THEN 1
                WHEN m.max_size > 0 AND (m.CurrentSizeMB >= (m.max_size * 8.0 / 1024.0 - 0.1)) THEN 1
                ELSE 0 
            END AS BIT
        ) AS IsCapped
    FROM FileRawMetrics AS m
),
FileSeverity AS (
    -- Computes severity based on space thresholds, autogrowth status, and caps.
    SELECT 
        m.*,
        CAST(
            CASE 
                -- 1. Critical Severity Conditions
                WHEN (m.FileType = 'ROWS' AND m.UsedSpacePercent >= c.StorageCriticalThresholdPercent)
                     OR (m.FileType = 'LOG' AND m.UsedSpacePercent >= c.LogCriticalThresholdPercent)
                     OR (m.IsCapped = 1 AND m.UsedSpacePercent >= c.StorageCriticalThresholdPercent)
                     THEN 'Critical'
                
                -- 2. Warning Severity Conditions
                WHEN (m.FileType = 'ROWS' AND m.UsedSpacePercent >= c.StorageWarningThresholdPercent)
                     OR (m.FileType = 'LOG' AND m.UsedSpacePercent >= c.LogWarningThresholdPercent)
                     OR (m.IsCapped = 1 AND m.UsedSpacePercent >= c.StorageWarningThresholdPercent)
                     THEN 'Warning'
                
                ELSE 'Healthy'
            END AS VARCHAR(10)
        ) AS Severity
    FROM FileMetrics AS m
    CROSS JOIN Config AS c
)
SELECT TOP (100) PERCENT
    -- 1. Database and File Identification
    DB_NAME() AS DatabaseName,
    LogicalFileName,
    PhysicalFilePath,
    FileType,

    -- 2. Size Metrics
    CurrentSizeMB,
    UsedSpaceMB,
    FreeSpaceMB,

    -- 3. Autogrowth & Capacity Constraints
    GrowthSetting,
    GrowthType,
    MaxSize,
    AutoGrowthEnabled,

    -- 4. Severity Classification
    Severity,

    -- 5. Recommendations
    CAST(
        CASE 
            WHEN Severity = 'Healthy' THEN 'No Action Required'
            WHEN FileType = 'LOG' THEN 'Investigate Log Usage'
            WHEN IsCapped = 1 THEN 'Increase Capacity'
            ELSE 'Monitor Growth'
        END AS VARCHAR(30)
    ) AS Recommendation,

    -- 6. Dynamic command generation for remediation
    -- Note: QUOTENAME is used on LogicalFileName to prevent SQL injection and syntax errors.
    CAST(
        CASE 
            WHEN Severity = 'Critical' THEN 
                CASE 
                    WHEN FileType = 'LOG' AND CAST(DATABASEPROPERTYEX(DB_NAME(), 'Recovery') AS VARCHAR(20)) = 'FULL' 
                        THEN 'BACKUP LOG ' + QUOTENAME(DB_NAME()) + ' TO DISK = ''/var/opt/mssql/backup/' + DB_NAME() + '_log.trn'';'
                    WHEN IsCapped = 1 AND MaxSize = 'No Growth'
                        THEN 'ALTER DATABASE ' + QUOTENAME(DB_NAME()) + ' MODIFY FILE (NAME = ' + QUOTENAME(LogicalFileName) + ', FILEGROWTH = 1024MB);'
                    WHEN IsCapped = 1 AND max_size > 0
                        THEN 'ALTER DATABASE ' + QUOTENAME(DB_NAME()) + ' MODIFY FILE (NAME = ' + QUOTENAME(LogicalFileName) + ', MAXSIZE = UNLIMITED);'
                    ELSE 
                        -- Pre-grow file by 10% or 1GB (whichever is larger) to avoid frequent autogrowth overhead
                        'ALTER DATABASE ' + QUOTENAME(DB_NAME()) + ' MODIFY FILE (NAME = ' + QUOTENAME(LogicalFileName) + ', SIZE = ' + 
                        CAST(CAST(CurrentSizeMB + CASE WHEN CurrentSizeMB * 0.1 > 1024.0 THEN CurrentSizeMB * 0.1 ELSE 1024.0 END AS INT) AS VARCHAR(20)) + 'MB);'
                END
            ELSE NULL 
        END AS NVARCHAR(1000)
    ) AS GeneratedCommand,

    -- 7. Metadata Tracker
    GETDATE() AS CollectedAt
FROM FileSeverity
ORDER BY FileType ASC, UsedSpacePercent DESC;
GO
