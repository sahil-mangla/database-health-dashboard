SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-11
-- Description: Monitoring view that reports on index fragmentation across the database.
--              Serves as a module for the Database Health Dashboard.
--
-- Purpose:     Identifies index fragmentation anomalies dynamically based on configuration thresholds.
-- Inputs:      dbo.HealthConfig (keys: FragmentationThreshold, WarningFragmentationThreshold, MinimumPageCount).
-- Outputs:     Tabular index health dataset containing DatabaseName, SchemaName, TableName, 
--              IndexName, IndexType, FragmentationPercent, PageCount, Severity, Recommendation, 
--              GeneratedCommand, CollectedAt.
-- Dependencies: sys.dm_db_index_physical_stats, sys.tables, sys.schemas, sys.indexes, dbo.HealthConfig.
--
-- Filters:     - Excludes heaps (index_id = 0)
--              - Excludes disabled indexes
--              - Excludes hypothetical indexes
--              - Excludes system tables
--              - Excludes tiny indexes dynamically based on MinimumPageCount config
--
-- Compatibility: SQL Server 2016 (13.x) and later (due to CREATE OR ALTER syntax).
-- =======================================================================================
CREATE OR ALTER VIEW dbo.vw_FragmentationReport
AS
WITH Config AS (
    -- Pivots configuration keys to columns and applies fallback defaults in case config rows are missing.
    SELECT 
        ISNULL(MAX(CASE WHEN ConfigKey = 'FragmentationThreshold' THEN CAST(ConfigValue AS FLOAT) END), 30.0) AS CriticalThreshold,
        ISNULL(MAX(CASE WHEN ConfigKey = 'WarningFragmentationThreshold' THEN CAST(ConfigValue AS FLOAT) END), 10.0) AS WarningThreshold,
        ISNULL(MAX(CASE WHEN ConfigKey = 'MinimumPageCount' THEN CAST(ConfigValue AS INT) END), 1000) AS MinPageCount
    FROM dbo.HealthConfig
)
SELECT TOP (100) PERCENT
    -- 1. Database and Object Identification
    DB_NAME(ips.database_id) AS DatabaseName,
    s.name AS SchemaName,
    t.name AS TableName,
    i.name AS IndexName,
    i.type_desc AS IndexType,

    -- 2. Metrics
    ips.avg_fragmentation_in_percent AS FragmentationPercent,
    ips.page_count AS PageCount,

    -- 3. Severity Classification
    CAST(
        CASE 
            WHEN ips.avg_fragmentation_in_percent < c.WarningThreshold THEN 'Healthy'
            WHEN ips.avg_fragmentation_in_percent >= c.WarningThreshold AND ips.avg_fragmentation_in_percent < c.CriticalThreshold THEN 'Warning'
            WHEN ips.avg_fragmentation_in_percent >= c.CriticalThreshold THEN 'Critical'
        END AS VARCHAR(10)
    ) AS Severity,

    -- 4. Recommendations
    CAST(
        CASE 
            WHEN ips.avg_fragmentation_in_percent < c.WarningThreshold THEN 'No Action'
            WHEN ips.avg_fragmentation_in_percent >= c.WarningThreshold AND ips.avg_fragmentation_in_percent < c.CriticalThreshold THEN 'Monitor'
            WHEN ips.avg_fragmentation_in_percent >= c.CriticalThreshold THEN 'Reorganize Index'
        END AS VARCHAR(25)
    ) AS Recommendation,

    -- 5. Dynamic command generation for remediation
    -- Note: QUOTENAME is used on Schema, Table, and Index names to prevent SQL injection 
    -- and syntax errors resulting from special characters or spaces.
    -- Commands are only generated for Critical fragmentation.
    CAST(
        CASE 
            WHEN ips.avg_fragmentation_in_percent >= c.CriticalThreshold THEN 
                'ALTER INDEX ' + QUOTENAME(i.name) + ' ON ' + QUOTENAME(s.name) + '.' + QUOTENAME(t.name) + ' REORGANIZE;'
            ELSE NULL 
        END AS NVARCHAR(1000)
    ) AS GeneratedCommand,

    -- 6. Metadata Tracker
    GETDATE() AS CollectedAt
FROM sys.dm_db_index_physical_stats(DB_ID(), NULL, NULL, NULL, 'LIMITED') AS ips
CROSS JOIN Config AS c
INNER JOIN sys.tables AS t 
    ON ips.object_id = t.object_id
INNER JOIN sys.schemas AS s 
    ON t.schema_id = s.schema_id
INNER JOIN sys.indexes AS i 
    ON ips.object_id = i.object_id 
    AND ips.index_id = i.index_id
WHERE i.index_id > 0              -- Exclude Heaps (index_id = 0)
  AND i.is_disabled = 0           -- Exclude Disabled Indexes
  AND i.is_hypothetical = 0       -- Exclude Hypothetical Indexes
  AND t.is_ms_shipped = 0         -- Exclude System Tables
  AND ips.page_count >= c.MinPageCount -- Dynamic Page Count Filter
ORDER BY ips.avg_fragmentation_in_percent DESC;
GO
