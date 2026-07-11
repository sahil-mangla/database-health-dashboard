SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-11
-- Description: Ingests current index fragmentation metrics from dbo.vw_FragmentationReport 
--              into dbo.HealthHistory inside an isolated transaction with TRY...CATCH handling.
--
-- Purpose:     Executes automated data ingestion of fragmentation telemetry snapshots in a safe transaction.
-- Inputs:      None (Queries local views).
-- Outputs:     Tabular execution metadata recordset containing Success (BIT), RowsInserted (INT),
--              ExecutionTimeMs (INT), and ExecutionMessage (NVARCHAR).
-- Dependencies: dbo.vw_FragmentationReport, dbo.HealthConfig, dbo.HealthHistory.
--
-- Note on Naming: The 'sp_' prefix is used to match project specifications. In production, 
--                 avoid 'sp_' prefix for user-defined procedures to prevent master database 
--                 search overhead.
--
-- Compatibility: SQL Server 2016 (13.x) and later.
-- =======================================================================================
CREATE OR ALTER PROCEDURE dbo.sp_CollectHealthSnapshot
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON; -- Ensure automatic rollback on execution error

    -- Start execution time tracking
    DECLARE @StartTime DATETIME2 = SYSDATETIME();
    DECLARE @EndTime DATETIME2;
    
    -- Local outcome tracking variables
    DECLARE @RowsInserted INT = 0;
    DECLARE @Success BIT = 0;
    DECLARE @ExecutionMessage NVARCHAR(1000) = N'';

    BEGIN TRY
        -- Start Transaction to protect data consistency
        BEGIN TRANSACTION;

        -- 1. Retrieve the warning and critical thresholds currently set in config
        -- This ensures we capture the exact evaluation parameters in the history table
        DECLARE @WarningThreshold NVARCHAR(256);
        DECLARE @CriticalThreshold NVARCHAR(256);

        SELECT @WarningThreshold = ConfigValue 
        FROM dbo.HealthConfig 
        WHERE ConfigKey = N'WarningFragmentationThreshold';

        SELECT @CriticalThreshold = ConfigValue 
        FROM dbo.HealthConfig 
        WHERE ConfigKey = N'FragmentationThreshold';

        -- Apply default fallbacks if configuration values are not present
        SET @WarningThreshold = ISNULL(@WarningThreshold, N'10');
        SET @CriticalThreshold = ISNULL(@CriticalThreshold, N'30');

        -- 2. Insert metrics from view into history table
        INSERT INTO dbo.HealthHistory (
            MetricCategory,
            MetricName,
            ResourceName,
            CurrentValue,
            NumericValue,
            Unit,
            ThresholdValue,
            Severity,
            Recommendation,
            GeneratedCommand,
            CollectedAt
        )
        SELECT 
            N'Index Fragmentation' AS MetricCategory,
            N'Average Fragmentation Percent' AS MetricName,
            -- Format resource fully as: [DatabaseName].[SchemaName].[TableName].[IndexName]
            QUOTENAME(DatabaseName) + N'.' + QUOTENAME(SchemaName) + N'.' + QUOTENAME(TableName) + N'.' + QUOTENAME(IndexName) AS ResourceName,
            CAST(FragmentationPercent AS NVARCHAR(256)) AS CurrentValue,
            CAST(FragmentationPercent AS DECIMAL(18,4)) AS NumericValue,
            N'%' AS Unit,
            N'Warning: ' + @WarningThreshold + N'%, Critical: ' + @CriticalThreshold + N'%' AS ThresholdValue,
            Severity,
            Recommendation,
            GeneratedCommand,
            CollectedAt
        FROM dbo.vw_FragmentationReport;

        SET @RowsInserted = @@ROWCOUNT;

        -- Commit the transaction on success
        COMMIT TRANSACTION;

        SET @Success = 1;
        SET @EndTime = SYSDATETIME();
        SET @ExecutionMessage = N'Health snapshot collected successfully. Category: Index Fragmentation.';
    END TRY
    BEGIN CATCH
        -- Rollback if active transaction exists
        IF @@TRANCOUNT > 0
        BEGIN
            ROLLBACK TRANSACTION;
        END

        SET @Success = 0;
        SET @RowsInserted = 0;
        SET @EndTime = SYSDATETIME();
        
        -- Formulate detailed failure message
        SET @ExecutionMessage = N'Error occurred during health snapshot collection. Message: ' + ERROR_MESSAGE() 
                                + N' (Line: ' + CAST(ERROR_LINE() AS NVARCHAR(10)) + N')';
    END CATCH;

    -- Return execution metadata recordset
    SELECT 
        @Success AS Success,
        @RowsInserted AS RowsInserted,
        DATEDIFF(MILLISECOND, @StartTime, @EndTime) AS ExecutionTimeMs,
        @ExecutionMessage AS ExecutionMessage;
END;
GO
