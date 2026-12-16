/*
  Inventarios: entradas (OIGN/IGN1) y salidas (OIGE/IGE1) de mercancía de SAP para la app de Inventarios
  cíclicos (repositorio Inventarios, cron /api/cron/sync-movimientos).

  Reemplaza a la API FastAPI del túnel de Cloudflare (endpoint /inventarios/?desde=&hasta=), que dejó de
  responder el 2026-11-09. Mismo patrón que Estados Financieros: el SP copia SAP a una tabla de
  Planos_Symphony, el SQL Server Agent lo corre y la Reporting API la expone en
  GET /api/v1/movimientos-mercancia. La app y la API nunca leen SAP directamente.

  Reglas (las del query de la API FastAPI, sin cambios):
    - Entradas: OIGN + IGN1, concepto IGN1.U_CONCEPENTRADAS, consolidado de [@FIR_ENTRADASMCIA].
    - Salidas:  OIGE + IGE1, concepto IGE1.U_CONCEPSALIDAS,  consolidado de [@FIR_SALIDASMCIA].
      Cantidad y total de línea en negativo.
    - Lista de precios: 'Último precio Determinado' si GroupNum es -1 o -2; si no, OPLN.ListName.
    - Comentarios: los primeros 250 caracteres.
    - Grano: una fila por Tipo (E/S) + DocEntry + LineNum.
    - Código de artículo y bodega sin espacios a los lados (la app los recortaba al guardar).

  Estrategia de carga:
    - Incremental (diaria): borra y recarga los últimos @DiasVentana días por fecha del documento, para
      recoger documentos registrados con fecha atrasada.
    - Completa (domingo): recarga desde el 2025-01-01.

  Compatibilidad: nivel 100. Sin CTE, APPLY, TRY_CONVERT, CREATE OR ALTER ni THROW (mismas reglas que
  sql/estados-financieros del repositorio de Indicadores). SAP solo se lee, con NOLOCK. Bitácora: dbo.Cargas_Log.

  Revisión y ejecución: SOLO el desarrollador, primero en pruebas si existe.
  Orden: 1) tabla  2) SP  3) primera carga  4) validación  5) job (en msdb)  6) permisos de la API
  Rollback: borrar los jobs (sección 5), el SP y la tabla. No toca SAP ni otros informes.
*/

USE [Planos_Symphony];
GO

/* ───────────── 1. Tabla de reporte (solo se crea si no existe) ───────────── */
IF OBJECT_ID(N'dbo.Informe_movimientos_mercancia', N'U') IS NULL
BEGIN
    CREATE TABLE dbo.Informe_movimientos_mercancia (
        Tipo                 char(1)         NOT NULL,   -- E = entrada (OIGN), S = salida (OIGE)
        DocEntry             int             NOT NULL,
        LineNum              int             NOT NULL,
        DocNum               int             NOT NULL,
        Fecha                date            NOT NULL,   -- DocDate
        Bodega               nvarchar(8)     NOT NULL,   -- WhsCode
        CodigoArticulo       nvarchar(50)    NOT NULL,   -- ItemCode
        DescripcionArticulo  nvarchar(200)   NULL,       -- Dscription
        Cantidad             numeric(19, 6)  NOT NULL,   -- Negativa en salidas
        Unidad               nvarchar(100)   NULL,       -- UnitMsr
        PrecioInventario     numeric(19, 6)  NULL,       -- StockPrice
        TotalLinea           numeric(19, 6)  NULL,       -- LineTotal, negativo en salidas
        Concepto             nvarchar(100)   NULL,       -- U_CONCEPENTRADAS / U_CONCEPSALIDAS
        ConceptoConsolidado  nvarchar(200)   NULL,       -- U_CptoConsolidado
        CentroCostos         nvarchar(20)    NULL,       -- OcrCode
        ListaPrecios         nvarchar(100)   NULL,
        Usuario              nvarchar(155)   NULL,       -- OUSR.U_NAME
        Referencia           nvarchar(100)   NULL,       -- Ref1
        Comentarios          nvarchar(250)   NULL,
        FechaCarga           datetime2(0)    NOT NULL,
        CONSTRAINT PK_Informe_movimientos_mercancia PRIMARY KEY CLUSTERED (Tipo, DocEntry, LineNum),
        CONSTRAINT CK_Informe_movimientos_mercancia_Tipo CHECK (Tipo IN ('E', 'S'))
    );

    -- La API pagina por rango de fechas
    CREATE NONCLUSTERED INDEX IX_Informe_movimientos_mercancia_Fecha
        ON dbo.Informe_movimientos_mercancia (Fecha, Tipo, DocEntry, LineNum);

    CREATE NONCLUSTERED INDEX IX_Informe_movimientos_mercancia_Bodega
        ON dbo.Informe_movimientos_mercancia (Bodega, Fecha);
END
GO

/* ───────────── 2. SP de actualización ───────────── */
IF OBJECT_ID(N'dbo.sp_Actualizar_Informe_movimientos_mercancia', N'P') IS NOT NULL
    DROP PROCEDURE dbo.sp_Actualizar_Informe_movimientos_mercancia;
GO

CREATE PROCEDURE dbo.sp_Actualizar_Informe_movimientos_mercancia
    @CargaCompleta bit = 0,    -- 1 = desde el 2025-01-01 (primera carga y domingo)
    @DiasVentana   int = 45    -- Incremental: días hacia atrás que se recargan
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Proceso    nvarchar(100) = N'Informe_movimientos_mercancia';
    DECLARE @Recurso    nvarchar(255) = N'sp_Actualizar_Informe_movimientos_mercancia';
    DECLARE @Inicio     datetime2(0) = sysdatetime();
    DECLARE @Modo       nvarchar(20) = CASE WHEN @CargaCompleta = 1 THEN N'COMPLETA' ELSE N'INCREMENTAL' END;
    DECLARE @FechaIni   date = '20250101';
    DECLARE @Hoy        date = CAST(GETDATE() AS date);
    DECLARE @Desde      date;
    DECLARE @Hasta      date;   -- exclusivo: mañana
    DECLARE @Eliminados int = 0;
    DECLARE @Insertados int = 0;
    DECLARE @Duplicados int = 0;
    DECLARE @Bloqueo    int;
    DECLARE @Error      nvarchar(4000);

    IF @DiasVentana IS NULL OR @DiasVentana < 1 OR @DiasVentana > 400
    BEGIN
        RAISERROR (N'@DiasVentana debe estar entre 1 y 400.', 16, 1);
        RETURN;
    END

    SET @Desde = CASE WHEN @CargaCompleta = 1 THEN @FechaIni ELSE DATEADD(DAY, -@DiasVentana, @Hoy) END;
    IF @Desde < @FechaIni SET @Desde = @FechaIni;
    SET @Hasta = DATEADD(DAY, 1, @Hoy);

    EXEC @Bloqueo = sp_getapplock
        @Resource = @Recurso, @LockMode = N'Exclusive', @LockOwner = N'Session', @LockTimeout = 0;
    IF @Bloqueo < 0
    BEGIN
        INSERT INTO dbo.Cargas_Log (Proceso, Modo, Inicio, Fin, Eliminados, Insertados, Error)
        VALUES (@Proceso, @Modo, @Inicio, sysdatetime(), 0, 0, N'Omitida: ya hay una carga en curso.');
        RETURN;
    END

    BEGIN TRY
        IF OBJECT_ID('tempdb..#Base') IS NOT NULL DROP TABLE #Base;

        CREATE TABLE #Base (
            Tipo                 char(1)         COLLATE DATABASE_DEFAULT NOT NULL,
            DocEntry             int             NOT NULL,
            LineNum              int             NOT NULL,
            DocNum               int             NOT NULL,
            Fecha                date            NOT NULL,
            Bodega               nvarchar(8)     COLLATE DATABASE_DEFAULT NOT NULL,
            CodigoArticulo       nvarchar(50)    COLLATE DATABASE_DEFAULT NOT NULL,
            DescripcionArticulo  nvarchar(200)   COLLATE DATABASE_DEFAULT NULL,
            Cantidad             numeric(19, 6)  NOT NULL,
            Unidad               nvarchar(100)   COLLATE DATABASE_DEFAULT NULL,
            PrecioInventario     numeric(19, 6)  NULL,
            TotalLinea           numeric(19, 6)  NULL,
            Concepto             nvarchar(100)   COLLATE DATABASE_DEFAULT NULL,
            ConceptoConsolidado  nvarchar(200)   COLLATE DATABASE_DEFAULT NULL,
            CentroCostos         nvarchar(20)    COLLATE DATABASE_DEFAULT NULL,
            ListaPrecios         nvarchar(100)   COLLATE DATABASE_DEFAULT NULL,
            Usuario              nvarchar(155)   COLLATE DATABASE_DEFAULT NULL,
            Referencia           nvarchar(100)   COLLATE DATABASE_DEFAULT NULL,
            Comentarios          nvarchar(250)   COLLATE DATABASE_DEFAULT NULL
        );

        /* ── Paso 1. Lectura de SAP ── */

        -- Entradas de mercancía
        INSERT INTO #Base
        SELECT
            'E',
            T1.DocEntry, T1.LineNum, T0.DocNum,
            CAST(T0.DocDate AS date),
            LTRIM(RTRIM(T1.WhsCode)),
            LTRIM(RTRIM(T1.ItemCode)),
            T1.Dscription,
            T1.Quantity,
            T1.UnitMsr,
            T1.StockPrice,
            T1.LineTotal,
            T1.U_CONCEPENTRADAS,
            T4.U_CptoConsolidado,
            T1.OcrCode,
            CASE WHEN T0.GroupNum IN (-1, -2) THEN N'Último precio Determinado' ELSE T3.ListName END,
            T2.U_NAME,
            T0.Ref1,
            LEFT(CAST(T0.Comments AS nvarchar(max)), 250)
        FROM [Firplak_SA].dbo.OIGN T0 WITH (NOLOCK)
            INNER JOIN [Firplak_SA].dbo.IGN1 T1 WITH (NOLOCK) ON T0.DocEntry = T1.DocEntry
            LEFT JOIN [Firplak_SA].dbo.[@FIR_ENTRADASMCIA] T4 WITH (NOLOCK) ON T1.U_CONCEPENTRADAS = T4.Code
            INNER JOIN [Firplak_SA].dbo.OUSR T2 WITH (NOLOCK) ON T0.UserSign = T2.USERID
            LEFT JOIN [Firplak_SA].dbo.OPLN T3 WITH (NOLOCK) ON T0.GroupNum = T3.ListNum
        WHERE T0.DocDate >= @Desde AND T0.DocDate < @Hasta
        OPTION (RECOMPILE);

        -- Salidas de mercancía (cantidad y total en negativo)
        INSERT INTO #Base
        SELECT
            'S',
            T1.DocEntry, T1.LineNum, T0.DocNum,
            CAST(T0.DocDate AS date),
            LTRIM(RTRIM(T1.WhsCode)),
            LTRIM(RTRIM(T1.ItemCode)),
            T1.Dscription,
            T1.Quantity * -1,
            T1.UnitMsr,
            T1.StockPrice,
            T1.LineTotal * -1,
            T1.U_CONCEPSALIDAS,
            T4.U_CptoConsolidado,
            T1.OcrCode,
            CASE WHEN T0.GroupNum IN (-1, -2) THEN N'Último precio Determinado' ELSE T3.ListName END,
            T2.U_NAME,
            T0.Ref1,
            LEFT(CAST(T0.Comments AS nvarchar(max)), 250)
        FROM [Firplak_SA].dbo.OIGE T0 WITH (NOLOCK)
            INNER JOIN [Firplak_SA].dbo.IGE1 T1 WITH (NOLOCK) ON T0.DocEntry = T1.DocEntry
            LEFT JOIN [Firplak_SA].dbo.[@FIR_SALIDASMCIA] T4 WITH (NOLOCK) ON T1.U_CONCEPSALIDAS = T4.Code
            INNER JOIN [Firplak_SA].dbo.OUSR T2 WITH (NOLOCK) ON T0.UserSign = T2.USERID
            LEFT JOIN [Firplak_SA].dbo.OPLN T3 WITH (NOLOCK) ON T0.GroupNum = T3.ListNum
        WHERE T0.DocDate >= @Desde AND T0.DocDate < @Hasta
        OPTION (RECOMPILE);

        -- Si el código de un concepto se repitiera en la tabla de conceptos, una línea saldría dos veces.
        SELECT @Duplicados = COUNT(1)
        FROM (SELECT 1 AS x FROM #Base GROUP BY Tipo, DocEntry, LineNum HAVING COUNT(1) > 1) d;
        IF @Duplicados > 0
        BEGIN
            SET @Error = N'Hay ' + CAST(@Duplicados AS nvarchar(10))
                       + N' líneas repetidas (tipo, DocEntry, LineNum). Se conserva la carga anterior.';
            RAISERROR (N'%s', 16, 1, @Error);
        END

        IF @CargaCompleta = 1 AND NOT EXISTS (SELECT 1 FROM #Base)
            RAISERROR (N'La carga completa no devolvió filas; se conserva la carga anterior.', 16, 1);

        /* ── Paso 2. Reemplazo de la ventana en la tabla de reporte ── */
        BEGIN TRANSACTION;

            DELETE FROM dbo.Informe_movimientos_mercancia WHERE Fecha >= @Desde;
            SET @Eliminados = @@ROWCOUNT;

            INSERT INTO dbo.Informe_movimientos_mercancia (
                Tipo, DocEntry, LineNum, DocNum, Fecha, Bodega, CodigoArticulo, DescripcionArticulo, Cantidad,
                Unidad, PrecioInventario, TotalLinea, Concepto, ConceptoConsolidado, CentroCostos, ListaPrecios,
                Usuario, Referencia, Comentarios, FechaCarga
            )
            SELECT
                b.Tipo, b.DocEntry, b.LineNum, b.DocNum, b.Fecha, b.Bodega, b.CodigoArticulo, b.DescripcionArticulo,
                b.Cantidad, b.Unidad, b.PrecioInventario, b.TotalLinea, b.Concepto, b.ConceptoConsolidado,
                b.CentroCostos, b.ListaPrecios, b.Usuario, b.Referencia, b.Comentarios, @Inicio
            FROM #Base b;
            SET @Insertados = @@ROWCOUNT;

        COMMIT TRANSACTION;

        INSERT INTO dbo.Cargas_Log (Proceso, Modo, Inicio, Fin, Eliminados, Insertados, Error)
        VALUES (@Proceso, @Modo, @Inicio, sysdatetime(), @Eliminados, @Insertados, NULL);

        DROP TABLE #Base;
        EXEC sp_releaseapplock @Resource = @Recurso, @LockOwner = N'Session';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        SET @Error = LEFT(ERROR_MESSAGE(), 4000);

        INSERT INTO dbo.Cargas_Log (Proceso, Modo, Inicio, Fin, Eliminados, Insertados, Error)
        VALUES (@Proceso, @Modo, @Inicio, sysdatetime(), 0, 0, @Error);

        EXEC sp_releaseapplock @Resource = @Recurso, @LockOwner = N'Session';
        RAISERROR (N'%s', 16, 1, @Error);
    END CATCH
END
GO

/* ───────────── 3. Primera carga (la ejecuta el desarrollador) ───────────── */
-- EXEC dbo.sp_Actualizar_Informe_movimientos_mercancia @CargaCompleta = 1;

/* ───────────── 4. Validación (solo lectura) ───────────── */

-- 4.1 Última carga: Error debe ser NULL
-- SELECT TOP (5) * FROM dbo.Cargas_Log WHERE Proceso = N'Informe_movimientos_mercancia' ORDER BY Inicio DESC;

-- 4.2 Filas por mes y tipo
-- SELECT YEAR(Fecha) AS Anio, MONTH(Fecha) AS Mes, Tipo, COUNT_BIG(1) AS Lineas, SUM(TotalLinea) AS Total
-- FROM dbo.Informe_movimientos_mercancia GROUP BY YEAR(Fecha), MONTH(Fecha), Tipo ORDER BY Anio, Mes, Tipo;

-- 4.3 Cuadre contra el query original en un mes cerrado (deben dar las mismas líneas y totales)
-- SELECT Tipo, Bodega, COUNT_BIG(1) AS Lineas, SUM(Cantidad) AS Cantidad, SUM(TotalLinea) AS Total
-- FROM dbo.Informe_movimientos_mercancia
-- WHERE Fecha >= '20261001' AND Fecha < '20261101'
-- GROUP BY Tipo, Bodega ORDER BY Tipo, Bodega;

/* ───────────── 5. Jobs (los crea el desarrollador con permisos en msdb) ─────────────
   - BI - Movimientos mercancía incremental: todos los días cada hora de 5:30 a 20:30. A la media hora para no coincidir con el cron
     de la app (6:00 a. m.), que lee la tabla por páginas; las horas siguientes dejan los ajustes del día en la API.
   - BI - Movimientos mercancía completa: domingo a las 3:30.
   Rollback:
     EXEC msdb.dbo.sp_delete_job @job_name = N'BI - Movimientos mercancía incremental', @delete_unused_schedule = 1;
     EXEC msdb.dbo.sp_delete_job @job_name = N'BI - Movimientos mercancía completa',    @delete_unused_schedule = 1;
*/
USE [msdb];
GO

DECLARE @JobInc binary(16);
DECLARE @JobCom binary(16);
DECLARE @Rc int;

IF EXISTS (SELECT 1 FROM msdb.dbo.sysjobs
           WHERE name IN (N'BI - Movimientos mercancía incremental', N'BI - Movimientos mercancía completa'))
BEGIN
    RAISERROR (N'Ya existe alguno de los jobs de movimientos de mercancía. Bórrelos primero (ver rollback).', 16, 1);
    RETURN;
END

BEGIN TRANSACTION;

EXEC @Rc = msdb.dbo.sp_add_job
    @job_name      = N'BI - Movimientos mercancía incremental',
    @enabled       = 1,
    @description   = N'Actualiza Planos_Symphony.dbo.Informe_movimientos_mercancia (entradas y salidas de mercancía de FIRPLAK_SA, últimos 45 días) para la app de Inventarios. Bitácora en dbo.Cargas_Log.',
    @category_name = N'[Uncategorized (Local)]',
    -- @owner_login_name = N'sa',   -- El mismo propietario de los demás jobs de BI
    @notify_level_eventlog = 2,
    @job_id        = @JobInc OUTPUT;
IF @Rc <> 0 GOTO Error;

EXEC @Rc = msdb.dbo.sp_add_jobstep
    @job_id            = @JobInc,
    @step_name         = N'Movimientos mercancía (incremental)',
    @step_id           = 1,
    @subsystem         = N'TSQL',
    @database_name     = N'Planos_Symphony',
    @command           = N'EXEC dbo.sp_Actualizar_Informe_movimientos_mercancia;',
    @retry_attempts    = 1,
    @retry_interval    = 5,
    @on_success_action = 1,
    @on_fail_action    = 2;
IF @Rc <> 0 GOTO Error;

EXEC @Rc = msdb.dbo.sp_add_jobschedule
    @job_id               = @JobInc,
    @name                 = N'Movimientos mercancía cada hora 5:30-20:30',
    @enabled              = 1,
    @freq_type            = 4,       -- Diario
    @freq_interval        = 1,
    @freq_subday_type     = 8,       -- Cada N horas
    @freq_subday_interval = 1,
    @active_start_time    = 53000,   -- 05:30:00
    @active_end_time      = 203000;  -- 20:30:00
IF @Rc <> 0 GOTO Error;

EXEC @Rc = msdb.dbo.sp_add_jobserver @job_id = @JobInc, @server_name = N'(local)';
IF @Rc <> 0 GOTO Error;

EXEC @Rc = msdb.dbo.sp_add_job
    @job_name      = N'BI - Movimientos mercancía completa',
    @enabled       = 1,
    @description   = N'Recarga desde FIRPLAK_SA todas las entradas y salidas de mercancía desde 2025-01-01 en Planos_Symphony.dbo.Informe_movimientos_mercancia. Bitácora en dbo.Cargas_Log (Modo = COMPLETA).',
    @category_name = N'[Uncategorized (Local)]',
    -- @owner_login_name = N'sa',
    @notify_level_eventlog = 2,
    @job_id        = @JobCom OUTPUT;
IF @Rc <> 0 GOTO Error;

EXEC @Rc = msdb.dbo.sp_add_jobstep
    @job_id            = @JobCom,
    @step_name         = N'Movimientos mercancía (completa)',
    @step_id           = 1,
    @subsystem         = N'TSQL',
    @database_name     = N'Planos_Symphony',
    @command           = N'EXEC dbo.sp_Actualizar_Informe_movimientos_mercancia @CargaCompleta = 1;',
    @retry_attempts    = 1,
    @retry_interval    = 15,
    @on_success_action = 1,
    @on_fail_action    = 2;
IF @Rc <> 0 GOTO Error;

EXEC @Rc = msdb.dbo.sp_add_jobschedule
    @job_id                 = @JobCom,
    @name                   = N'Movimientos mercancía domingo 3:30',
    @enabled                = 1,
    @freq_type              = 8,     -- Semanal
    @freq_interval          = 1,     -- Domingo
    @freq_recurrence_factor = 1,
    @freq_subday_type       = 1,
    @active_start_time      = 33000; -- 03:30:00
IF @Rc <> 0 GOTO Error;

EXEC @Rc = msdb.dbo.sp_add_jobserver @job_id = @JobCom, @server_name = N'(local)';
IF @Rc <> 0 GOTO Error;

COMMIT TRANSACTION;
PRINT N'Jobs de movimientos de mercancía creados.';
GOTO Fin;

Error:
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    RAISERROR (N'No se pudieron crear los jobs de movimientos de mercancía; no quedó nada a medias.', 16, 1);

Fin:
GO

/* ───────────── 6. Permisos de la API (solo lectura de la tabla) ─────────────
   Usuario de la API: el de REPORT_DB_USER del .env del servidor ([informes] según la wiki de Indicadores;
   confirmarlo con SELECT name FROM Planos_Symphony.sys.database_principals WHERE type IN ('S','U');).
*/
USE [Planos_Symphony];
GO
-- GRANT SELECT ON OBJECT::dbo.Informe_movimientos_mercancia TO [informes];
