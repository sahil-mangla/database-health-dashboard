SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-12
-- Description: Centralized stored procedure that consolidates telemetry from the 
--              Fragmentation, Storage, and Deadlock monitoring views.
--              Computes overall database health, prints a formatted text report,
--              and returns structured status and findings datasets.
--
-- Purpose:     Consolidates multi-module telemetry into an executive summary and dynamic alerts.
-- Inputs:      None (Queries local views).
-- Outputs:     Result Set 1: Executive Dashboard Summary Header (ExecutionTime, OverallStatus, 
--                            CriticalFindings, WarningFindings, HealthyComponents).
--              Result Set 2: Consolidated Alerts & Recommendations (Category, ResourceName, 
--                            Severity, Recommendation, GeneratedCommand).
--              Additionally prints a formatted ASCII report to the database output stream.
-- Dependencies: dbo.vw_FragmentationReport, dbo.vw_StorageHealthReport, dbo.vw_DeadlockReport.
--
-- Compatibility: SQL Server 2016 (13.x) and later.
-- =======================================================================================
CREATE OR ALTER PROCEDURE dbo.sp_DatabaseHealthDashboard
AS
BEGIN
    SET NOCOUNT ON;

    -- Start execution timing and logging
    DECLARE @ExecutionTime DATETIME2 = SYSDATETIME();

    -- 1. Create temporary tables to cache view results.
    -- Crucial for performance: prevents multiple redundant queries/scans on heavy DMVs.
    CREATE TABLE #FragReport (
        DatabaseName NVARCHAR(128),
        SchemaName NVARCHAR(128),
        TableName NVARCHAR(128),
        IndexName NVARCHAR(128),
        IndexType NVARCHAR(60),
        FragmentationPercent FLOAT,
        PageCount BIGINT,
        Severity VARCHAR(10),
        Recommendation VARCHAR(25),
        GeneratedCommand NVARCHAR(1000),
        CollectedAt DATETIME
    );

    CREATE TABLE #StorageReport (
        DatabaseName NVARCHAR(128),
        LogicalFileName NVARCHAR(128),
        PhysicalFilePath NVARCHAR(260),
        FileType VARCHAR(10),
        CurrentSizeMB DECIMAL(18, 2),
        UsedSpaceMB DECIMAL(18, 2),
        FreeSpaceMB DECIMAL(18, 2),
        GrowthSetting VARCHAR(30),
        GrowthType VARCHAR(20),
        MaxSize VARCHAR(30),
        AutoGrowthEnabled BIT,
        Severity VARCHAR(10),
        Recommendation VARCHAR(30),
        GeneratedCommand NVARCHAR(1000),
        CollectedAt DATETIME
    );

    CREATE TABLE #DeadlockReport (
        EventTime DATETIME2,
        DatabaseName NVARCHAR(128),
        DeadlockVictim NVARCHAR(100),
        VictimSPID INT,
        ObjectName NVARCHAR(512),
        DeadlockCount INT,
        Severity VARCHAR(10),
        Recommendation VARCHAR(30),
        CollectedAt DATETIME
    );

    -- 2. Populate cached telemetry
    INSERT INTO #FragReport
    SELECT DatabaseName, SchemaName, TableName, IndexName, IndexType, FragmentationPercent, PageCount, Severity, Recommendation, GeneratedCommand, CollectedAt
    FROM dbo.vw_FragmentationReport;

    INSERT INTO #StorageReport
    SELECT DatabaseName, LogicalFileName, PhysicalFilePath, FileType, CurrentSizeMB, UsedSpaceMB, FreeSpaceMB, GrowthSetting, GrowthType, MaxSize, AutoGrowthEnabled, Severity, Recommendation, GeneratedCommand, CollectedAt
    FROM dbo.vw_StorageHealthReport;

    INSERT INTO #DeadlockReport
    SELECT EventTime, DatabaseName, DeadlockVictim, VictimSPID, ObjectName, DeadlockCount, Severity, Recommendation, CollectedAt
    FROM dbo.vw_DeadlockReport;

    -- 3. Calculate Summary Counts
    DECLARE @CriticalCount INT = 0;
    DECLARE @WarningCount INT = 0;
    DECLARE @HealthyCount INT = 0;

    SELECT @CriticalCount = COUNT(*) FROM #FragReport WHERE Severity = 'Critical';
    SELECT @CriticalCount = @CriticalCount + COUNT(*) FROM #StorageReport WHERE Severity = 'Critical';
    SELECT @CriticalCount = @CriticalCount + COUNT(*) FROM #DeadlockReport WHERE Severity = 'Critical';

    SELECT @WarningCount = COUNT(*) FROM #FragReport WHERE Severity = 'Warning';
    SELECT @WarningCount = @WarningCount + COUNT(*) FROM #StorageReport WHERE Severity = 'Warning';
    SELECT @WarningCount = @WarningCount + COUNT(*) FROM #DeadlockReport WHERE Severity = 'Warning';

    -- Storage health counts individual files
    SELECT @HealthyCount = COUNT(*) FROM #StorageReport WHERE Severity = 'Healthy';

    -- Index fragmentation: counts as healthy (1 component) if no fragmented indexes are in alert status
    SELECT @HealthyCount = @HealthyCount + CASE WHEN NOT EXISTS (SELECT 1 FROM #FragReport WHERE Severity IN ('Warning', 'Critical')) THEN 1 ELSE 0 END;

    -- Deadlocks: counts as healthy (1 component) if no recent deadlock records exist
    SELECT @HealthyCount = @HealthyCount + CASE WHEN NOT EXISTS (SELECT 1 FROM #DeadlockReport) THEN 1 ELSE 0 END;

    -- 4. Compute Overall Health Status using Practical Engineering Judgement
    -- Any Critical error causes overall status to be Critical (immediate danger).
    -- Warnings without Critical errors result in Warning status (maintenance required).
    -- Zero warnings or criticals results in Healthy status.
    DECLARE @OverallStatus VARCHAR(15);
    IF @CriticalCount > 0
        SET @OverallStatus = 'Critical';
    ELSE IF @WarningCount > 0
        SET @OverallStatus = 'Warning';
    ELSE
        SET @OverallStatus = 'Healthy';

    -- 5. Format and print visual dashboard to Messages tab for SSMS users
    DECLARE @DashboardText NVARCHAR(MAX) = N'';

    SET @DashboardText = @DashboardText + N'=================================================' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'DATABASE HEALTH DASHBOARD' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'=================================================' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'Execution Time:      ' + CONVERT(NVARCHAR(30), @ExecutionTime, 120) + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'Overall Status:      ' + UPPER(@OverallStatus) + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'-------------------------------------------------' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'Summary Statistics:' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'  Critical Findings:  ' + CAST(@CriticalCount AS NVARCHAR(10)) + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'  Warning Findings:   ' + CAST(@WarningCount AS NVARCHAR(10)) + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'  Healthy Components: ' + CAST(@HealthyCount AS NVARCHAR(10)) + CHAR(13) + CHAR(10) + CHAR(13) + CHAR(10);

    -- Section A: Fragmentation Summary
    SET @DashboardText = @DashboardText + N'=================================================' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'Fragmentation Summary' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'=================================================' + CHAR(13) + CHAR(10);
    IF EXISTS (SELECT 1 FROM #FragReport)
    BEGIN
        SELECT @DashboardText = @DashboardText + ISNULL(
            (SELECT N'- ' + SchemaName + N'.' + TableName + N' (' + IndexName + N'): ' + Severity + N' (' + CAST(CAST(FragmentationPercent AS DECIMAL(18,1)) AS NVARCHAR(10)) + N'%) - ' + Recommendation + CHAR(13) + CHAR(10)
             FROM #FragReport
             ORDER BY FragmentationPercent DESC
             FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), N'');
    END
    ELSE
    BEGIN
        SET @DashboardText = @DashboardText + N'All indexes are healthy (or below page count thresholds).' + CHAR(13) + CHAR(10);
    END
    SET @DashboardText = @DashboardText + CHAR(13) + CHAR(10);

    -- Section B: Storage Summary
    SET @DashboardText = @DashboardText + N'=================================================' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'Storage Summary' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'=================================================' + CHAR(13) + CHAR(10);
    IF EXISTS (SELECT 1 FROM #StorageReport)
    BEGIN
        SELECT @DashboardText = @DashboardText + ISNULL(
            (SELECT N'- ' + LogicalFileName + N' (' + FileType + N'): ' + Severity + N' - ' + CAST(CurrentSizeMB AS NVARCHAR(20)) + N' MB (Used: ' + CAST(UsedSpaceMB AS NVARCHAR(20)) + N' MB, Free: ' + CAST(FreeSpaceMB AS NVARCHAR(20)) + N' MB) - ' + Recommendation + CHAR(13) + CHAR(10)
             FROM #StorageReport
             ORDER BY FileType ASC, UsedSpaceMB DESC
             FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), N'');
    END
    ELSE
    BEGIN
        SET @DashboardText = @DashboardText + N'No database storage files monitored.' + CHAR(13) + CHAR(10);
    END
    SET @DashboardText = @DashboardText + CHAR(13) + CHAR(10);

    -- Section C: Deadlock Summary
    SET @DashboardText = @DashboardText + N'=================================================' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'Deadlock Summary' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'=================================================' + CHAR(13) + CHAR(10);
    IF EXISTS (SELECT 1 FROM #DeadlockReport)
    BEGIN
        SELECT @DashboardText = @DashboardText + ISNULL(
            (SELECT N'- ' + CONVERT(NVARCHAR(30), EventTime, 120) + N': ' + Severity + N' deadlock in ' + DatabaseName + N' (Victim SPID: ' + CAST(VictimSPID AS NVARCHAR(10)) + N', Object: ' + ISNULL(ObjectName, N'N/A') + N')' + CHAR(13) + CHAR(10)
             FROM #DeadlockReport
             ORDER BY EventTime DESC
             FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), N'');
    END
    ELSE
    BEGIN
        SET @DashboardText = @DashboardText + N'No recent deadlocks detected in ring buffer.' + CHAR(13) + CHAR(10);
    END
    SET @DashboardText = @DashboardText + CHAR(13) + CHAR(10);

    -- Section D: Consolidated Recommendations
    SET @DashboardText = @DashboardText + N'=================================================' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'Consolidated Recommendations' + CHAR(13) + CHAR(10);
    SET @DashboardText = @DashboardText + N'=================================================' + CHAR(13) + CHAR(10);

    DECLARE @RecCount INT = 0;
    
    IF EXISTS (SELECT 1 FROM #FragReport WHERE Severity IN ('Warning', 'Critical'))
    BEGIN
        SELECT @DashboardText = @DashboardText + ISNULL(
            (SELECT N'[' + Severity + N'] Index ' + SchemaName + N'.' + TableName + N'.' + IndexName + N': ' + Recommendation + 
                    CASE WHEN GeneratedCommand IS NOT NULL THEN N' (Remediation: ' + GeneratedCommand + N')' ELSE N'' END + CHAR(13) + CHAR(10)
             FROM #FragReport
             WHERE Severity IN ('Warning', 'Critical')
             FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), N'');
        SET @RecCount = @RecCount + 1;
    END

    IF EXISTS (SELECT 1 FROM #StorageReport WHERE Severity IN ('Warning', 'Critical'))
    BEGIN
        SELECT @DashboardText = @DashboardText + ISNULL(
            (SELECT N'[' + Severity + N'] Storage File ' + LogicalFileName + N': ' + Recommendation + 
                    CASE WHEN GeneratedCommand IS NOT NULL THEN N' (Remediation: ' + GeneratedCommand + N')' ELSE N'' END + CHAR(13) + CHAR(10)
             FROM #StorageReport
             WHERE Severity IN ('Warning', 'Critical')
             FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), N'');
        SET @RecCount = @RecCount + 1;
    END

    IF EXISTS (SELECT 1 FROM #DeadlockReport)
    BEGIN
        SELECT @DashboardText = @DashboardText + ISNULL(
            (SELECT N'[' + Severity + N'] Deadlock in ' + DatabaseName + N' on ' + ISNULL(ObjectName, N'N/A') + N': ' + Recommendation + CHAR(13) + CHAR(10)
             FROM #DeadlockReport
             FOR XML PATH(''), TYPE).value('.', 'NVARCHAR(MAX)'), N'');
        SET @RecCount = @RecCount + 1;
    END

    IF @RecCount = 0
    BEGIN
        SET @DashboardText = @DashboardText + N'No actionable recommendations. Database health is optimal!' + CHAR(13) + CHAR(10);
    END
    SET @DashboardText = @DashboardText + N'=================================================' + CHAR(13) + CHAR(10);

    -- Output printed block
    PRINT @DashboardText;

    -- 6. Return Structured Datasets for application integration
    -- Result Set 1: Executive Dashboard Summary Header
    SELECT 
        @ExecutionTime AS ExecutionTime,
        @OverallStatus AS OverallStatus,
        @CriticalCount AS CriticalFindings,
        @WarningCount AS WarningFindings,
        @HealthyCount AS HealthyComponents;

    -- Result Set 2: Consolidated Alerts & Recommendations
    SELECT 
        'Index Fragmentation' AS Category,
        SchemaName + N'.' + TableName + N'.' + IndexName AS ResourceName,
        Severity,
        Recommendation,
        GeneratedCommand
    FROM #FragReport
    WHERE Severity IN ('Warning', 'Critical')

    UNION ALL

    SELECT 
        'Storage Capacity' AS Category,
        LogicalFileName + N' (' + FileType + N')' AS ResourceName,
        Severity,
        Recommendation,
        GeneratedCommand
    FROM #StorageReport
    WHERE Severity IN ('Warning', 'Critical')

    UNION ALL

    SELECT 
        'Database Deadlocks' AS Category,
        DatabaseName + ISNULL(N'.' + ObjectName, N'') AS ResourceName,
        Severity,
        Recommendation,
        NULL AS GeneratedCommand
    FROM #DeadlockReport

    ORDER BY Severity DESC, Category ASC;

    -- Clean up temporary tables
    DROP TABLE #FragReport;
    DROP TABLE #StorageReport;
    DROP TABLE #DeadlockReport;
END;
GO
