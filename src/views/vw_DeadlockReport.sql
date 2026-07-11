SET ANSI_NULLS ON;
SET QUOTED_IDENTIFIER ON;
GO

-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-12
-- Description: Monitoring view that extracts and parses recent deadlock events from 
--              the system health extended event session ring buffer target.
--              Serves as a deadlock detection module for the Database Health Dashboard.
--
-- Purpose:     Parses and shreds volatile XML deadlock reports dynamically from memory ring buffers.
-- Inputs:      dbo.HealthConfig (keys: DeadlockThreshold).
-- Outputs:     Tabular deadlock events data: EventTime, DatabaseName, DeadlockVictim,
--              VictimSPID, ObjectName, DeadlockCount, Severity, Recommendation, CollectedAt.
-- Dependencies: sys.dm_os_ring_buffers, dbo.HealthConfig.
--
-- Filters:     Extracts only 'xml_deadlock_report' events.
--
-- Limitations: Memory-resident ring buffers are circular and roll over. 
--              Object name resolution depends on XML contents and database status.
--
-- Compatibility: SQL Server 2016 (13.x) and later (due to CREATE OR ALTER syntax).
-- =======================================================================================
CREATE OR ALTER VIEW dbo.vw_DeadlockReport
AS
WITH Config AS (
    -- Pivots configuration keys to columns and applies fallback defaults.
    SELECT 
        ISNULL(MAX(CASE WHEN ConfigKey = 'DeadlockThreshold' THEN CAST(ConfigValue AS INT) END), 1) AS DeadlockThreshold
    FROM dbo.HealthConfig
),
RawRingBuffer AS (
    -- Reads raw XML record data from sys.dm_os_ring_buffers.
    -- ring_buffer_type 'RING_BUFFER_XE' corresponds to Extended Event session targets.
    SELECT 
        CAST(rb.record AS XML) AS RecordXML
    FROM sys.dm_os_ring_buffers AS rb
    WHERE rb.ring_buffer_type = 'RING_BUFFER_XE'
),
IntermediateDeadlocks AS (
    -- Shreds XML to isolate individual xml_deadlock_report events and extract basic attributes
    SELECT 
        e.x.value('(@timestamp)[1]', 'DATETIME2') AS EventTime,
        e.x.value('(data[@name="xml_report"]/value/deadlock/process-list/process[1]/@currentdb)[1]', 'INT') AS DatabaseID,
        e.x.value('(data[@name="xml_report"]/value/deadlock/victim-list/victimProcess/@id)[1]', 'NVARCHAR(100)') AS VictimProcessID,
        e.x.query('data[@name="xml_report"]/value/deadlock') AS DeadlockGraphNode,
        
        -- Extraction of objectname from keylock, pagelock, or objectlock resource lists.
        -- Gracefully returns NULL if object name information is missing or unresolved.
        COALESCE(
            e.x.value('(data[@name="xml_report"]/value/deadlock/resources/keylock/@objectname)[1]', 'NVARCHAR(512)'),
            e.x.value('(data[@name="xml_report"]/value/deadlock/resources/pagelock/@objectname)[1]', 'NVARCHAR(512)'),
            e.x.value('(data[@name="xml_report"]/value/deadlock/resources/objectlock/@objectname)[1]', 'NVARCHAR(512)')
        ) AS ObjectName
    FROM RawRingBuffer
    CROSS APPLY RecordXML.nodes('/Record/event[@name="xml_deadlock_report"]') AS e(x)
),
ParsedDeadlocks AS (
    -- Evaluates victim details and performance metrics from the isolated deadlock XML graph
    SELECT 
        d.EventTime,
        d.DatabaseID,
        DB_NAME(d.DatabaseID) AS DatabaseName,
        d.VictimProcessID AS DeadlockVictim,
        
        -- Retrieve SPID matching the victim process ID using sql:column referencing
        d.DeadlockGraphNode.value('(deadlock/process-list/process[@id = sql:column("VictimProcessID")]/@spid)[1]', 'INT') AS VictimSPID,
        d.ObjectName,
        
        -- Retrieve transactional metrics for impact assessment
        d.DeadlockGraphNode.value('(deadlock/process-list/process[@id = sql:column("VictimProcessID")]/@logused)[1]', 'BIGINT') AS LogUsedBytes,
        d.DeadlockGraphNode.value('(deadlock/process-list/process[@id = sql:column("VictimProcessID")]/@waittime)[1]', 'BIGINT') AS WaitTimeMs
    FROM IntermediateDeadlocks AS d
)
SELECT TOP (100) PERCENT
    -- 1. Timing & Scope
    EventTime,
    ISNULL(DatabaseName, N'Unknown') AS DatabaseName,
    
    -- 2. Victim & Target Details
    DeadlockVictim,
    VictimSPID,
    ObjectName,
    
    -- 3. Metrics
    1 AS DeadlockCount, -- Each row is an individual deadlock event occurrence
    
    -- 4. Severity Classification
    -- System transactions, major rollbacks (> 10MB), and long wait states (> 30s) are Critical.
    -- Other application-level deadlocks are flagged as Warning.
    CAST(
        CASE 
            WHEN VictimSPID <= 50 THEN 'Critical'
            WHEN LogUsedBytes > 10485760 THEN 'Critical'
            WHEN WaitTimeMs > 30000 THEN 'Critical'
            ELSE 'Warning'
        END AS VARCHAR(10)
    ) AS Severity,
    
    -- 5. Recommendations
    CAST(
        CASE 
            WHEN VictimSPID <= 50 THEN 'Review transaction scope'
            WHEN LogUsedBytes > 10485760 THEN 'Investigate application locking'
            WHEN WaitTimeMs > 30000 THEN 'Check lock ordering'
            ELSE 'Monitor recurring deadlocks'
        END AS VARCHAR(30)
    ) AS Recommendation,
    
    -- 6. Metadata Tracker
    GETDATE() AS CollectedAt
FROM ParsedDeadlocks
ORDER BY EventTime DESC;
GO
