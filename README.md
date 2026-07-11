# SQL Server Database Health Dashboard (V1.0)

A modular, production-quality database monitoring and diagnostic engine built for Microsoft SQL Server 2016 (13.x) and later. This project aggregates telemetry from server dynamic management views (DMVs) and diagnostic ring buffers to evaluate index fragmentation, database file space capacity, and deadlock events, rendering unified status reports and automated remediation commands.

---

## 🛠️ Project Architecture & Decoupled Design

The dashboard is built on a decoupled, configuration-driven schema. Threshold values, filters, and monitoring scopes are stored dynamically in the config table, ensuring database monitors remain operational without code modifications.

```mermaid
graph TD
    subgraph Configuration Layer
        HC[dbo.HealthConfig]
    end
    
    subgraph Data Source Views
        FR[dbo.vw_FragmentationReport]
        SR[dbo.vw_StorageHealthReport]
        DR[dbo.vw_DeadlockReport]
    end
    
    subgraph Telemetry & Logging
        HH[dbo.HealthHistory]
        SP_Snap[dbo.sp_CollectHealthSnapshot]
    end
    
    subgraph Consolidated Reporting
        SP_Dash[dbo.sp_DatabaseHealthDashboard]
    end

    HC -->|Dynamic Thresholds| FR
    HC -->|Dynamic Thresholds| SR
    HC -->|Dynamic Thresholds| DR
    
    FR -->|Insert| SP_Snap
    SP_Snap -->|Persist Logs| HH
    
    FR -->|Query| SP_Dash
    SR -->|Query| SP_Dash
    DR -->|Query| SP_Dash
```

---

## 📦 Core Modules

### 1. Configuration & History Layer
*   **[HealthConfig.sql](src/tables/HealthConfig.sql):** Centralized key-value store for warning/critical thresholds and monitor filters. An AFTER UPDATE trigger automatically updates UTC timestamps.
*   **[HealthHistory.sql](src/tables/HealthHistory.sql):** Chronological logging table storing time-series health telemetry. Leverages a clustered index on `CollectedAt` to optimize partition purging and range queries.
*   **[InsertDefaultConfig.sql](src/scripts/InsertDefaultConfig.sql):** Idempotent seed script utilizing a T-SQL `MERGE` statement to define default thresholds.

### 2. Diagnostic Views
*   **[vw_FragmentationReport.sql](src/views/vw_FragmentationReport.sql):** Evaluates index page fragmentation using `sys.dm_db_index_physical_stats`. Filters out heaps, disabled/hypothetical indexes, and small tables dynamically.
*   **[vw_StorageHealthReport.sql](src/views/vw_StorageHealthReport.sql):** Integrates `sys.database_files` and `sys.master_files` to monitor allocated space, free space, and autogrowth properties. Dynamic rules flags growth-capped or autogrowth-disabled files approaching capacity.
*   **[vw_DeadlockReport.sql](src/views/vw_DeadlockReport.sql):** Queries the circular extended event memory-resident ring buffer (`sys.dm_os_ring_buffers`). Uses XML shredding and XPath variables to resolve victim transaction SPIDs and affected objects.

### 3. Orchestration Procedures
*   **[sp_CollectHealthSnapshot.sql](src/stored_procedures/sp_CollectHealthSnapshot.sql):** Ingests live telemetry into the history table under an isolated database transaction with robust `TRY...CATCH` rollback protections (`XACT_ABORT`).
*   **[sp_DatabaseHealthDashboard.sql](src/stored_procedures/sp_DatabaseHealthDashboard.sql):** The central dashboard landing page. Caches dynamic views into local TempDB tables to prevent query compilation bottlenecks, prints a formatted ASCII summary, and outputs structured datasets.

---

## 🚀 Getting Started & Installation

### 1. Deploy Database Schema
Execute the DDL scripts in the following order:
```sql
-- 1. Create tables
:r ./src/tables/HealthConfig.sql
:r ./src/tables/HealthHistory.sql

-- 2. Seed configuration keys
:r ./src/scripts/InsertDefaultConfig.sql

-- 3. Deploy monitoring views
:r ./src/views/vw_FragmentationReport.sql
:r ./src/views/vw_StorageHealthReport.sql
:r ./src/views/vw_DeadlockReport.sql

-- 4. Deploy stored procedures
:r ./src/stored_procedures/sp_CollectHealthSnapshot.sql
:r ./src/stored_procedures/sp_DatabaseHealthDashboard.sql
```

### 2. Run Diagnostics
Query the executive summary directly in SQL Server Management Studio (SSMS):
```sql
EXEC dbo.sp_DatabaseHealthDashboard;
```

---

## 🧪 Verification & Test Execution
Self-contained integration scripts are provided under the `tests/` directory to simulate alerting states and verify dynamic views behavior:
- Run [verify_vw_FragmentationReport.sql](tests/verify_vw_FragmentationReport.sql) to mock data index page insertion, row deletion, and threshold evaluation.
- Run [verify_vw_StorageHealthReport.sql](tests/verify_vw_StorageHealthReport.sql) to check storage metrics and test dynamic threshold changes.
- Run [verify_vw_DeadlockReport.sql](tests/verify_vw_DeadlockReport.sql) to check deadlock parser XML compiling stability.
- Run [verify_sp_DatabaseHealthDashboard.sql](tests/verify_sp_DatabaseHealthDashboard.sql) to verify consolidated dashboard output formats.
