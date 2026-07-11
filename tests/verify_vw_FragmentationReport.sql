-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-11
-- Description: Verification script for the dynamic configuration architecture.
--              Deploys HealthConfig, seeds default config data, creates a mock table,
--              loads data, queries the view, changes the threshold, and queries again
--              to prove dynamic thresholds work correctly.
--              Also executes sp_CollectHealthSnapshot to verify database telemetry collection.
--
-- Purpose:     Validates the end-to-end integration and dynamic thresholds of the fragmentation monitor.
-- Inputs:      None (Self-contained execution script).
-- Outputs:     Messages and query output tables proving view responsiveness.
-- Dependencies: dbo.HealthConfig, dbo.HealthHistory, dbo.vw_FragmentationReport, 
--               dbo.sp_CollectHealthSnapshot.
-- =======================================================================================

-- 1. Deploy Table and Trigger
-- (Assume src/tables/HealthConfig.sql has been run)

-- 2. Seed Configuration Data
-- (Assume src/scripts/InsertDefaultConfig.sql has been run)

-- 3. Setup Test Schema and Table
IF SCHEMA_ID('TestMonitor') IS NULL
    EXEC('CREATE SCHEMA TestMonitor;');
GO

IF OBJECT_ID('TestMonitor.FragTestTable', 'U') IS NOT NULL
    DROP TABLE TestMonitor.FragTestTable;
GO

CREATE TABLE TestMonitor.FragTestTable (
    ID INT IDENTITY(1,1),
    UniqueKey UNIQUEIDENTIFIER DEFAULT NEWID(),
    Payload CHAR(2000) DEFAULT 'A',
    CONSTRAINT PK_FragTestTable PRIMARY KEY CLUSTERED (ID)
);
GO

-- 4. Create a Non-Clustered Index to Monitor
CREATE NONCLUSTERED INDEX IX_FragTestTable_UniqueKey 
ON TestMonitor.FragTestTable (UniqueKey);
GO

-- 5. Insert dummy data to reach > 1000 pages to satisfy size filter (default is 1000)
PRINT 'Inserting 5000 rows to establish index pages...';
SET NOCOUNT ON;
BEGIN TRANSACTION;
DECLARE @i INT = 0;
WHILE @i < 5000
BEGIN
    INSERT INTO TestMonitor.FragTestTable DEFAULT VALUES;
    SET @i = @i + 1;
END;
COMMIT TRANSACTION;
GO

-- 6. Generate fragmentation by deleting every alternate row and re-inserting with random keys
PRINT 'Generating fragmentation by deleting alternate rows and inserting out-of-order...';
DELETE FROM TestMonitor.FragTestTable WHERE ID % 2 = 0;
GO

DECLARE @j INT = 0;
WHILE @j < 1500
BEGIN
    INSERT INTO TestMonitor.FragTestTable (UniqueKey) VALUES (NEWID());
    SET @j = @j + 1;
END;
GO

-- 7. Query the view with Default Config (FragmentationThreshold = 30)
PRINT '--- Query 1: Default Configurations (Threshold is 30%) ---';
SELECT 
    DatabaseName, SchemaName, TableName, IndexName,
    FragmentationPercent, PageCount, Severity, Recommendation,
    GeneratedCommand
FROM dbo.vw_FragmentationReport
WHERE TableName = 'FragTestTable';
GO

-- 8. Dynamically change the Threshold to 15% and check if the view updates automatically
PRINT 'Updating Critical FragmentationThreshold to 15%...';
UPDATE dbo.HealthConfig
SET ConfigValue = '15'
WHERE ConfigKey = 'FragmentationThreshold';
GO

-- 9. Query the view again to observe severity and command changes
PRINT '--- Query 2: Updated Configurations (Threshold is now 15%) ---';
SELECT 
    DatabaseName, SchemaName, TableName, IndexName,
    FragmentationPercent, PageCount, Severity, Recommendation,
    GeneratedCommand
FROM dbo.vw_FragmentationReport
WHERE TableName = 'FragTestTable';
GO

-- 10. Execute the stored procedure to log the metrics in HealthHistory
PRINT 'Executing dbo.sp_CollectHealthSnapshot...';
EXEC dbo.sp_CollectHealthSnapshot;
GO

-- 11. Verify the telemetry row was written to HealthHistory
PRINT '--- Query 3: HealthHistory Telemetry Entries ---';
SELECT 
    HistoryID,
    MetricCategory,
    MetricName,
    ResourceName,
    CurrentValue,
    NumericValue,
    Unit,
    ThresholdValue,
    Severity,
    Recommendation,
    CollectedAt,
    CreatedAt
FROM dbo.HealthHistory
WHERE ResourceName LIKE '%FragTestTable%';
GO

-- 12. Restore Configuration and Clean up
UPDATE dbo.HealthConfig
SET ConfigValue = '30'
WHERE ConfigKey = 'FragmentationThreshold';
GO

-- DROP TABLE TestMonitor.FragTestTable;
-- DROP SCHEMA TestMonitor;
-- GO
