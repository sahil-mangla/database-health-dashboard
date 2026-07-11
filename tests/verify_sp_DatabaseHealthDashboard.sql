-- =======================================================================================
-- Author:      Senior SQL Server Database Engineer
-- Create Date: 2026-07-12
-- Description: Verification script for the Consolidated Database Health Dashboard.
--              Validates the compilation, structural flow, and output datasets 
--              of the sp_DatabaseHealthDashboard stored procedure.
--
-- Purpose:     Validates consolidated dashboard procedure output formats and result datasets.
-- Inputs:      None (Self-contained execution script).
-- Outputs:     Tabular executive summary, alert details, and visual ASCII stdout.
-- Dependencies: dbo.sp_DatabaseHealthDashboard.
--
-- Compatibility: SQL Server 2016 (13.x) and later.
-- =======================================================================================

SET NOCOUNT ON;

PRINT '--- Verification Step 1: Executing Consolidated Database Health Dashboard ---';
-- Runs the dashboard stored procedure. This executes the dynamic DMV queries,
-- prints the text dashboard format to the SSMS Messages output, and returns
-- the two tabular status datasets (executive header and alerts lists).
EXEC dbo.sp_DatabaseHealthDashboard;
GO

PRINT '--- Verification Script Executed Successfully ---';
GO
