SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-11
-- Description: Centralized time-series database health logging table.
--              Stores metrics across all monitoring modules (defragmentation, disk space, 
--              deadlocks, transaction logs) to support trends, reporting, and anomaly detection.
--
-- Purpose:     Serves as a historical storage table for tracking monitoring alerts and telemetry snapshots.
-- Inputs:      None (Self-contained historical schema).
-- Outputs:     Persistent historical records.
-- Dependencies: None.
--
-- Optimization: Uses a clustered index on CollectedAt to optimize time-series queries 
--               and sequential inserts, leaving the Primary Key as a non-clustered index.
--
-- Compatibility: SQL Server 2016 (13.x) and later.
-- =======================================================================================

IF OBJECT_ID('dbo.HealthHistory', 'U') IS NULL
BEGIN
    CREATE TABLE dbo.HealthHistory (
        -- 1. Identity Key & Timing (HistoryID is PK but Non-Clustered)
        HistoryID BIGINT IDENTITY(1,1) NOT NULL,
        
        -- 2. Categorization
        MetricCategory NVARCHAR(50) NOT NULL,
        MetricName NVARCHAR(100) NOT NULL,
        
        -- 3. Scope / Affected Resource
        ResourceName NVARCHAR(512) NOT NULL,
        
        -- 4. Metrics & Evaluation
        CurrentValue NVARCHAR(256) NOT NULL,
        NumericValue DECIMAL(18,4) NULL, -- Optional helper for mathematical trend computations
        Unit NVARCHAR(20) NOT NULL,
        ThresholdValue NVARCHAR(256) NOT NULL,
        
        -- 5. Analysis
        Severity VARCHAR(15) NOT NULL,
        Recommendation NVARCHAR(500) NULL,
        GeneratedCommand NVARCHAR(MAX) NULL,
        
        -- 6. Timestamps
        CollectedAt DATETIME2 NOT NULL,
        CreatedAt DATETIME2 NOT NULL,

        -- Primary Key Constraint (Non-Clustered)
        CONSTRAINT PK_HealthHistory PRIMARY KEY NONCLUSTERED (HistoryID),

        -- Integrity Constraints
        CONSTRAINT CK_HealthHistory_Severity CHECK (Severity IN ('Healthy', 'Warning', 'Critical')),
        CONSTRAINT CK_HealthHistory_MetricCategory_NotEmpty CHECK (LEN(TRIM(MetricCategory)) > 0),
        CONSTRAINT CK_HealthHistory_MetricName_NotEmpty CHECK (LEN(TRIM(MetricName)) > 0),
        CONSTRAINT CK_HealthHistory_ResourceName_NotEmpty CHECK (LEN(TRIM(ResourceName)) > 0),
        CONSTRAINT CK_HealthHistory_Unit_NotEmpty CHECK (LEN(TRIM(Unit)) > 0),
        
        -- Defaults
        CONSTRAINT DF_HealthHistory_CreatedAt DEFAULT SYSUTCDATETIME() FOR CreatedAt
    );

    -- Clustered Index on CollectedAt (Time-series Optimization)
    -- This physically stores data sequentially by timestamp, significantly speeding up 
    -- date-range reports and archival/cleanup partitions.
    CREATE CLUSTERED INDEX CX_HealthHistory_CollectedAt 
    ON dbo.HealthHistory (CollectedAt);

    -- Index optimized for Category-based historical analysis
    -- Covers: "Show trend for Index Fragmentation over the last 30 days"
    CREATE NONCLUSTERED INDEX IX_HealthHistory_MetricCategory_CollectedAt
    ON dbo.HealthHistory (MetricCategory, CollectedAt)
    INCLUDE (MetricName, ResourceName, CurrentValue, NumericValue, Severity);

    -- Index optimized for Dashboard Alerting
    -- Covers: "Get all Critical warnings in the database within the last 24 hours"
    CREATE NONCLUSTERED INDEX IX_HealthHistory_Severity_CollectedAt
    ON dbo.HealthHistory (Severity, CollectedAt)
    INCLUDE (MetricCategory, MetricName, ResourceName, CurrentValue);
    
    PRINT 'HealthHistory table and indexes created successfully.';
END;
ELSE
BEGIN
    PRINT 'HealthHistory table already exists.';
END;
GO
