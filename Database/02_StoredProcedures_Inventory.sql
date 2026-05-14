USE PLPSOFT_HOTEL_DB;
GO

-- SP NHAP KHO

CREATE PROCEDURE inventory.sp_StockIn
    -- Các thông tin đầu vào khi nhập kho
    @WarehouseID  INT,           -- Kho nào
    @ProductID    INT,           -- Sản phẩm gì
    @Quantity     DECIMAL(10,2), -- Số lượng nhập
    @Unit         NVARCHAR(50),  -- Đơn vị (Thùng, Lon, Kg...)
    @UnitPrice    DECIMAL(18,2), -- Giá nhập
    @BatchNumber  VARCHAR(50),   -- Số lô hàng
    @ExpiryDate   DATE,          -- Hạn sử dụng
    @ReceiptID    INT,           -- ID phiếu nhập
    @CreatedBy    INT            -- ID nhân viên thực hiện
AS
BEGIN
    -- Không cho hiện thông báo thừa
    SET NOCOUNT ON;

    -- Bắt đầu transaction (nếu lỗi giữa chừng sẽ hủy hết)
    BEGIN TRANSACTION;

    BEGIN TRY

        -- BƯỚC 1: Thêm lô hàng mới vào StockBatches
        INSERT INTO inventory.StockBatches
            (WarehouseID, ProductID, ReceiptID, BatchNumber, 
             ExpiryDate, Quantity, UnitPrice, ReceivedDate)
        VALUES
            (@WarehouseID, @ProductID, @ReceiptID, @BatchNumber,
             @ExpiryDate, @Quantity, @UnitPrice, GETDATE());

        -- BƯỚC 2: Cộng tồn kho vào StockBalances
        -- Nếu chưa có dòng → tạo mới
        -- Nếu đã có → cộng thêm số lượng

        IF EXISTS (
            SELECT 1 FROM inventory.StockBalances
            WHERE WarehouseID = @WarehouseID 
              AND ProductID = @ProductID
        )
        BEGIN
            -- Đã có → cộng thêm
            UPDATE inventory.StockBalances
            SET Quantity  = Quantity + @Quantity,
                UpdatedAt = SYSDATETIME()
            WHERE WarehouseID = @WarehouseID 
              AND ProductID   = @ProductID;
        END
        ELSE
        BEGIN
            -- Chưa có → tạo mới
            INSERT INTO inventory.StockBalances
                (WarehouseID, ProductID, Quantity, Unit, MinLevel, MaxLevel)
            VALUES
                (@WarehouseID, @ProductID, @Quantity, @Unit, 0, 0);
        END

        -- BƯỚC 3: Ghi nhật ký thẻ kho StockTransactions

        DECLARE @TonKhoSau DECIMAL(10,2);

        -- Lấy tồn kho hiện tại sau khi cộng
        SELECT @TonKhoSau = Quantity
        FROM inventory.StockBalances
        WHERE WarehouseID = @WarehouseID 
          AND ProductID   = @ProductID;

        INSERT INTO inventory.StockTransactions
            (WarehouseID, ProductID, TxType, Quantity, 
             BalanceAfter, RefCode, RefID, CreatedBy)
        VALUES
            (@WarehouseID, @ProductID, 'IN_PURCHASE', @Quantity,
             @TonKhoSau, 'RECEIPT', @ReceiptID, @CreatedBy);

        -- Tất cả thành công → xác nhận lưu
        COMMIT TRANSACTION;

    END TRY
    BEGIN CATCH
        -- Có lỗi → hủy hết, không lưu gì cả
        ROLLBACK TRANSACTION;

        -- Thông báo lỗi
        THROW;
    END CATCH
END;
GO
-- SP XUAT KHO FIFO  

CREATE PROCEDURE inventory.sp_StockOut
    @WarehouseID  INT,
    @ProductID    INT,
    @Quantity     DECIMAL(10,2),
    @IssueType    VARCHAR(20),
    @IssueID      INT,
    @CreatedBy    INT
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRANSACTION;

    BEGIN TRY

        -- Kiểm tra tồn kho có đủ không
        DECLARE @TonKhoHienTai DECIMAL(10,2);

        SELECT @TonKhoHienTai = ISNULL(Quantity, 0)
        FROM inventory.StockBalances
        WHERE WarehouseID = @WarehouseID 
          AND ProductID   = @ProductID;

        -- Nếu không đủ hàng → báo lỗi
        DECLARE @ThongBao NVARCHAR(200);
        SET @ThongBao = N'Khong du hang! Ton kho: ' 
                      + CAST(ISNULL(@TonKhoHienTai,0) AS VARCHAR(20)) 
                      + N', Can xuat: ' 
                      + CAST(@Quantity AS VARCHAR(20));

        IF ISNULL(@TonKhoHienTai, 0) < @Quantity
        BEGIN
            RAISERROR(@ThongBao, 16, 1);
            ROLLBACK TRANSACTION;
            RETURN;
        END

        -- Xuất theo FIFO
        DECLARE @ConLaiCanXuat DECIMAL(10,2);
        DECLARE @BatchID       INT;
        DECLARE @BatchQty      DECIMAL(10,2);
        DECLARE @LayRa         DECIMAL(10,2);

        SET @ConLaiCanXuat = @Quantity;

        DECLARE cur_FIFO CURSOR FOR
            SELECT BatchID, Quantity
            FROM inventory.StockBatches
            WHERE WarehouseID = @WarehouseID
              AND ProductID   = @ProductID
              AND Quantity    > 0
              AND IsActive    = 1
            ORDER BY ExpiryDate ASC;

        OPEN cur_FIFO;
        FETCH NEXT FROM cur_FIFO INTO @BatchID, @BatchQty;

        WHILE @@FETCH_STATUS = 0 AND @ConLaiCanXuat > 0
        BEGIN
            IF @BatchQty >= @ConLaiCanXuat
                SET @LayRa = @ConLaiCanXuat;
            ELSE
                SET @LayRa = @BatchQty;

            -- Trừ số lượng trong lô
            UPDATE inventory.StockBatches
            SET Quantity = Quantity - @LayRa
            WHERE BatchID = @BatchID;

            -- Ghi nhật ký từng lô
            INSERT INTO inventory.StockTransactions
                (WarehouseID, ProductID, BatchID, TxType,
                 Quantity, BalanceAfter, RefCode, RefID, CreatedBy)
            VALUES
                (@WarehouseID, @ProductID, @BatchID, @IssueType,
                 -@LayRa, 0, 'ISSUE', @IssueID, @CreatedBy);

            SET @ConLaiCanXuat = @ConLaiCanXuat - @LayRa;
            FETCH NEXT FROM cur_FIFO INTO @BatchID, @BatchQty;
        END

        CLOSE cur_FIFO;
        DEALLOCATE cur_FIFO;

        -- Trừ tồn kho StockBalances
        UPDATE inventory.StockBalances
        SET Quantity  = Quantity - @Quantity,
            UpdatedAt = SYSDATETIME()
        WHERE WarehouseID = @WarehouseID
          AND ProductID   = @ProductID;

        -- Cập nhật BalanceAfter đúng
        DECLARE @TonKhoSau DECIMAL(10,2);

        SELECT @TonKhoSau = Quantity
        FROM inventory.StockBalances
        WHERE WarehouseID = @WarehouseID
          AND ProductID   = @ProductID;

        UPDATE inventory.StockTransactions
        SET BalanceAfter = @TonKhoSau
        WHERE RefID      = @IssueID
          AND TxType     = @IssueType
          AND CreatedBy  = @CreatedBy
          AND BalanceAfter = 0;

        COMMIT TRANSACTION;

    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO


-- SP KIEM KE

CREATE PROCEDURE inventory.sp_ConfirmInventoryCheck
    @CheckID    INT,  -- ID phiếu kiểm kê
    @CreatedBy  INT   -- ID nhân viên duyệt
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRANSACTION;

    BEGIN TRY

        -- Kiểm tra phiếu kiểm kê có tồn tại không
        IF NOT EXISTS (
            SELECT 1 FROM inventory.InventoryChecks
            WHERE CheckID = @CheckID
        )
        BEGIN
            DECLARE @Loi NVARCHAR(200);
            SET @Loi = N'Khong tim thay phieu kiem ke ID: ' 
                     + CAST(@CheckID AS VARCHAR(10));
            RAISERROR(@Loi, 16, 1);
            ROLLBACK TRANSACTION;
            RETURN;
        END

        -- Lấy WarehouseID từ phiếu kiểm kê
        DECLARE @WarehouseID INT;
        SELECT @WarehouseID = WarehouseID
        FROM inventory.InventoryChecks
        WHERE CheckID = @CheckID;


        -- Duyệt từng dòng trong phiếu kiểm kê

        DECLARE @ProductID    INT;
        DECLARE @SystemQty    DECIMAL(10,2);
        DECLARE @ActualQty    DECIMAL(10,2);
        DECLARE @ChenLech     DECIMAL(10,2);
        DECLARE @TonKhoSau    DECIMAL(10,2);
        DECLARE @TxType       VARCHAR(20);

        DECLARE cur_Check CURSOR FOR
            SELECT ProductID, SystemQty, ActualQty
            FROM inventory.InventoryCheckItems
            WHERE CheckID  = @CheckID
              AND ActualQty IS NOT NULL; -- Chỉ xử lý dòng đã điền số thực tế

        OPEN cur_Check;
        FETCH NEXT FROM cur_Check 
            INTO @ProductID, @SystemQty, @ActualQty;

        WHILE @@FETCH_STATUS = 0
        BEGIN
            SET @ChenLech = @ActualQty - @SystemQty;

            -- Chỉ xử lý nếu có chênh lệch
            IF @ChenLech <> 0
            BEGIN
                -- Xác định loại điều chỉnh
                IF @ChenLech > 0
                    SET @TxType = 'ADJ_IN';   -- Thực tế nhiều hơn → cộng thêm
                ELSE
                    SET @TxType = 'ADJ_OUT';  -- Thực tế ít hơn → trừ bớt

                -- Cập nhật tồn kho StockBalances
                IF EXISTS (
                    SELECT 1 FROM inventory.StockBalances
                    WHERE WarehouseID = @WarehouseID
                      AND ProductID   = @ProductID
                )
                BEGIN
                    UPDATE inventory.StockBalances
                    SET Quantity  = @ActualQty,
                        UpdatedAt = SYSDATETIME()
                    WHERE WarehouseID = @WarehouseID
                      AND ProductID   = @ProductID;
                END
                ELSE
                BEGIN
                    -- Chưa có dòng → tạo mới
                    INSERT INTO inventory.StockBalances
                        (WarehouseID, ProductID, Quantity, Unit)
                    VALUES
                        (@WarehouseID, @ProductID, @ActualQty, N'Cai');
                END

                -- Lấy tồn kho sau khi điều chỉnh
                SELECT @TonKhoSau = Quantity
                FROM inventory.StockBalances
                WHERE WarehouseID = @WarehouseID
                  AND ProductID   = @ProductID;

                -- Ghi nhật ký StockTransactions
                INSERT INTO inventory.StockTransactions
                    (WarehouseID, ProductID, TxType, Quantity,
                     BalanceAfter, RefCode, RefID, CreatedBy)
                VALUES
                    (@WarehouseID, @ProductID, @TxType, @ChenLech,
                     @TonKhoSau, 'CHECK', @CheckID, @CreatedBy);
            END

            FETCH NEXT FROM cur_Check
                INTO @ProductID, @SystemQty, @ActualQty;
        END

        CLOSE cur_Check;
        DEALLOCATE cur_Check;

        -- Cập nhật trạng thái phiếu kiểm kê → ADJUSTED
        UPDATE inventory.InventoryChecks
        SET Status      = 'ADJUSTED',
            ConfirmedBy = @CreatedBy,
            ConfirmedAt = SYSDATETIME()
        WHERE CheckID = @CheckID;

        COMMIT TRANSACTION;

    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- VIEW CANH BAO TON KHO

CREATE VIEW inventory.vw_StockAlert
AS
    SELECT 
        b.WarehouseID,
        w.WarehouseName,
        b.ProductID,
        b.Quantity        AS TonKhoHienTai,
        b.MinLevel        AS MucToiThieu,
        b.MaxLevel        AS MucToiDa,
        b.Unit,
        -- Loại cảnh báo
        CASE 
            WHEN b.Quantity <= b.MinLevel THEN N'THIEU HANG - Can mua them'
            WHEN b.Quantity >= b.MaxLevel AND b.MaxLevel > 0 
                                          THEN N'DU HANG - Ngung mua'
            ELSE N'BINH THUONG'
        END AS CanhBao,
        -- Cảnh báo lô hàng sắp hết hạn (dưới 30 ngày)
        (
            SELECT COUNT(*) 
            FROM inventory.StockBatches sb
            WHERE sb.WarehouseID = b.WarehouseID
              AND sb.ProductID   = b.ProductID
              AND sb.Quantity    > 0
              AND sb.IsActive    = 1
              AND DATEDIFF(DAY, GETDATE(), sb.ExpiryDate) <= 30
              AND sb.ExpiryDate  IS NOT NULL
        ) AS SoLoSapHetHan
    FROM inventory.StockBalances b
    JOIN inventory.Warehouses w ON b.WarehouseID = w.WarehouseID;
GO

-- Đặt MinLevel để test cảnh báo
UPDATE inventory.StockBalances
SET MinLevel = 4, MaxLevel = 20
WHERE WarehouseID = 1 AND ProductID = 1;

-- Xem cảnh báo
SELECT * FROM inventory.vw_StockAlert;