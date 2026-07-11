SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-11
-- Description: Centralized configuration table storing thresholds, limits, and settings
--              for the Database Health Dashboard monitoring modules.
--
-- Purpose:     Provides a dynamic configuration lookup table for defining warning and
--              critical thresholds, page count filters, and deadlock monitoring targets.
-- Inputs:      None (Self-contained lookup table).
-- Outputs:     A lookup schema for configurations.
-- Dependencies: None.
--
-- Compatibility: SQL Server 2016 (13.x) and later.
-- =======================================================================================

IF OBJECT_ID('dbo.HealthConfig', 'U') IS NULL
BEGIN
    CREATE TABLE dbo.HealthConfig (
        ConfigKey NVARCHAR(100) NOT NULL,
        ConfigValue NVARCHAR(256) NOT NULL,
        Description NVARCHAR(500) NULL,
        LastUpdated DATETIME2 NOT NULL,

        -- Primary Key Constraint
        CONSTRAINT PK_HealthConfig PRIMARY KEY CLUSTERED (ConfigKey),

        -- General Integrity Constraints
        CONSTRAINT CK_HealthConfig_ConfigKey_NotEmpty CHECK (LEN(TRIM(ConfigKey)) > 0),
        CONSTRAINT CK_HealthConfig_ConfigValue_NotEmpty CHECK (LEN(TRIM(ConfigValue)) > 0),
        CONSTRAINT DF_HealthConfig_LastUpdated DEFAULT SYSUTCDATETIME() FOR LastUpdated
    );
END;
GO

-- Create an trigger to automatically update LastUpdated timestamp on modification
CREATE OR ALTER TRIGGER dbo.trg_HealthConfig_UpdateTimestamp
ON dbo.HealthConfig
AFTER UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    -- Avoid recursive trigger execution and only update if data actually changed
    IF UPDATE(ConfigValue) OR UPDATE(Description)
    BEGIN
        UPDATE hc
        SET hc.LastUpdated = SYSUTCDATETIME()
        FROM dbo.HealthConfig AS hc
        INNER JOIN inserted AS i 
            ON hc.ConfigKey = i.ConfigKey;
    END
END;
GO
