USE PLPSOFT_HOTEL_DB;
GO

-- BẢNG 1: Nhóm nhà cung cấp
CREATE TABLE inventory.SupplierGroups (
    GroupID     INT IDENTITY(1,1) PRIMARY KEY,
    GroupCode   VARCHAR(20)    NOT NULL UNIQUE,
    GroupName   NVARCHAR(100)  NOT NULL,
    Description NVARCHAR(255)  NULL,
    IsActive    BIT            NOT NULL DEFAULT 1,
    CreatedAt   DATETIME2      NOT NULL DEFAULT SYSDATETIME()
);
GO

-- BẢNG 2: Nhà cung cấp
CREATE TABLE inventory.Suppliers (
    SupplierID   INT IDENTITY(1,1) PRIMARY KEY,
    GroupID      INT            NULL REFERENCES inventory.SupplierGroups(GroupID),
    SupplierCode VARCHAR(20)    NOT NULL UNIQUE,
    SupplierName NVARCHAR(200)  NOT NULL,
    ContactName  NVARCHAR(100)  NULL,
    Phone        VARCHAR(20)    NULL,
    Email        VARCHAR(100)   NULL,
    Address      NVARCHAR(300)  NULL,
    TaxCode      VARCHAR(20)    NULL,
    IsActive     BIT            NOT NULL DEFAULT 1,
    CreatedAt    DATETIME2      NOT NULL DEFAULT SYSDATETIME()
);
GO

-- BẢNG 3: Kho hàng
CREATE TABLE inventory.Warehouses (
    WarehouseID   INT IDENTITY(1,1) PRIMARY KEY,
    WarehouseCode VARCHAR(20)   NOT NULL UNIQUE,
    WarehouseName NVARCHAR(100) NOT NULL,
    -- Loại kho: MAIN=Tổng, MINIBAR, KITCHEN=Bếp, LINEN=Đồ vải
    WarehouseType VARCHAR(20)   NOT NULL DEFAULT 'MAIN',
    Location      NVARCHAR(200) NULL,
    IsActive      BIT           NOT NULL DEFAULT 1,
    CreatedAt     DATETIME2     NOT NULL DEFAULT SYSDATETIME()
);
GO

-- BẢNG 4: Quy đổi đơn vị (VD: 1 Thùng = 24 Lon)
CREATE TABLE inventory.UnitConversions (
    ConversionID   INT IDENTITY(1,1) PRIMARY KEY,
    ProductID      INT            NOT NULL, -- Tham chiếu sang master_data sau
    FromUnit       NVARCHAR(50)   NOT NULL,
    ToUnit         NVARCHAR(50)   NOT NULL,
    ConversionRate DECIMAL(10,4)  NOT NULL, -- 1 FromUnit = ConversionRate ToUnit
    IsActive       BIT            NOT NULL DEFAULT 1
);
GO

-- BẢNG 5: Lý do điều chỉnh kho
CREATE TABLE inventory.AdjustmentReasons (
    ReasonID    INT IDENTITY(1,1) PRIMARY KEY,
    ReasonCode  VARCHAR(20)   NOT NULL UNIQUE,
    ReasonName  NVARCHAR(100) NOT NULL,
    -- Loại: ADJ_IN=tăng, ADJ_OUT=giảm, BOTH=cả hai
    ReasonType  VARCHAR(10)   NOT NULL DEFAULT 'BOTH',
    IsActive    BIT           NOT NULL DEFAULT 1
);
GO
USE PLPSOFT_HOTEL_DB;
GO

-- BẢNG 6: Đơn đặt hàng (Purchase Order)
CREATE TABLE inventory.PurchaseOrders (
    POID         INT IDENTITY(1,1) PRIMARY KEY,
    POCode       VARCHAR(30)    NOT NULL UNIQUE,
    SupplierID   INT            NOT NULL REFERENCES inventory.Suppliers(SupplierID),
    -- Trạng thái: DRAFT, APPROVED, PARTIAL, COMPLETED, CANCELLED
    Status       VARCHAR(20)    NOT NULL DEFAULT 'DRAFT',
    OrderDate    DATE           NOT NULL DEFAULT GETDATE(),
    ExpectedDate DATE           NULL,
    TotalAmount  DECIMAL(18,2)  NOT NULL DEFAULT 0,
    Note         NVARCHAR(500)  NULL,
    CreatedBy    INT            NOT NULL, -- ID nhân viên (từ Module 1)
    ApprovedBy   INT            NULL,     -- ID người duyệt
    ApprovedAt   DATETIME2      NULL,
    CreatedAt    DATETIME2      NOT NULL DEFAULT SYSDATETIME()
);
GO

-- BẢNG 7: Chi tiết đơn đặt hàng
CREATE TABLE inventory.PurchaseOrderItems (
    ItemID      INT IDENTITY(1,1) PRIMARY KEY,
    POID        INT            NOT NULL REFERENCES inventory.PurchaseOrders(POID),
    ProductID   INT            NOT NULL, -- Từ master_data.Products
    Unit        NVARCHAR(50)   NOT NULL,
    OrderQty    DECIMAL(10,2)  NOT NULL,
    ReceivedQty DECIMAL(10,2)  NOT NULL DEFAULT 0,
    UnitPrice   DECIMAL(18,2)  NOT NULL DEFAULT 0,
    TotalPrice  AS (OrderQty * UnitPrice) PERSISTED, -- Tự tính
    Note        NVARCHAR(300)  NULL
);
GO

-- BẢNG 8: Phiếu nhập kho
CREATE TABLE inventory.PurchaseReceipts (
    ReceiptID   INT IDENTITY(1,1) PRIMARY KEY,
    ReceiptCode VARCHAR(30)    NOT NULL UNIQUE,
    POID        INT            NULL REFERENCES inventory.PurchaseOrders(POID),
    WarehouseID INT            NOT NULL REFERENCES inventory.Warehouses(WarehouseID),
    ReceiptDate DATE           NOT NULL DEFAULT GETDATE(),
    -- Trạng thái: DRAFT, CONFIRMED
    Status      VARCHAR(20)    NOT NULL DEFAULT 'DRAFT',
    Note        NVARCHAR(500)  NULL,
    CreatedBy   INT            NOT NULL,
    ConfirmedBy INT            NULL,
    ConfirmedAt DATETIME2      NULL,
    CreatedAt   DATETIME2      NOT NULL DEFAULT SYSDATETIME()
);
GO

-- BẢNG 9: Chi tiết phiếu nhập (ghi Lô + Hạn sử dụng)
CREATE TABLE inventory.PurchaseReceiptItems (
    ItemID      INT IDENTITY(1,1) PRIMARY KEY,
    ReceiptID   INT            NOT NULL REFERENCES inventory.PurchaseReceipts(ReceiptID),
    ProductID   INT            NOT NULL,
    Unit        NVARCHAR(50)   NOT NULL,
    ReceivedQty DECIMAL(10,2)  NOT NULL,
    UnitPrice   DECIMAL(18,2)  NOT NULL DEFAULT 0,
    BatchNumber VARCHAR(50)    NULL, -- Số lô hàng
    ExpiryDate  DATE           NULL, -- Hạn sử dụng
    Note        NVARCHAR(300)  NULL
);
GO
USE PLPSOFT_HOTEL_DB;
GO

-- BẢNG 10: Quản lý lô hàng (hỗ trợ FIFO)
CREATE TABLE inventory.StockBatches (
    BatchID      INT IDENTITY(1,1) PRIMARY KEY,
    WarehouseID  INT            NOT NULL REFERENCES inventory.Warehouses(WarehouseID),
    ProductID    INT            NOT NULL,
    ReceiptID    INT            NULL REFERENCES inventory.PurchaseReceipts(ReceiptID),
    BatchNumber  VARCHAR(50)    NULL,
    ExpiryDate   DATE           NULL, -- Dùng để sắp xếp FIFO
    Quantity     DECIMAL(10,2)  NOT NULL DEFAULT 0, -- Còn lại trong lô
    UnitPrice    DECIMAL(18,2)  NOT NULL DEFAULT 0,
    ReceivedDate DATE           NOT NULL DEFAULT GETDATE(),
    IsActive     BIT            NOT NULL DEFAULT 1
);
GO

-- BẢNG 11: Tồn kho tức thời
CREATE TABLE inventory.StockBalances (
    BalanceID   INT IDENTITY(1,1) PRIMARY KEY,
    WarehouseID INT            NOT NULL REFERENCES inventory.Warehouses(WarehouseID),
    ProductID   INT            NOT NULL,
    Quantity    DECIMAL(10,2)  NOT NULL DEFAULT 0,
    MinLevel    DECIMAL(10,2)  NOT NULL DEFAULT 0, -- Cảnh báo thiếu hàng
    MaxLevel    DECIMAL(10,2)  NOT NULL DEFAULT 0, -- Cảnh báo dư hàng
    Unit        NVARCHAR(50)   NOT NULL,
    UpdatedAt   DATETIME2      NOT NULL DEFAULT SYSDATETIME(),
    CONSTRAINT UQ_Balance UNIQUE (WarehouseID, ProductID) -- Mỗi SP/Kho chỉ 1 dòng
);
GO

-- BẢNG 12: Phiếu xuất kho
CREATE TABLE inventory.GoodsIssues (
    IssueID     INT IDENTITY(1,1) PRIMARY KEY,
    IssueCode   VARCHAR(30)    NOT NULL UNIQUE,
    -- Loại: TRANSFER=điều chuyển, CONSUMPTION=tiêu hao, DAMAGE=hỏng, EXPIRED=hết hạn, SALE=bán Minibar
    IssueType   VARCHAR(20)    NOT NULL,
    FromWarehouseID INT        NOT NULL REFERENCES inventory.Warehouses(WarehouseID),
    ToWarehouseID   INT        NULL REFERENCES inventory.Warehouses(WarehouseID), -- NULL nếu không phải TRANSFER
    IssueDate   DATE           NOT NULL DEFAULT GETDATE(),
    Status      VARCHAR(20)    NOT NULL DEFAULT 'DRAFT',
    Note        NVARCHAR(500)  NULL,
    RefID       INT            NULL, -- ID tham chiếu (VD: FolioID từ M3)
    CreatedBy   INT            NOT NULL,
    CreatedAt   DATETIME2      NOT NULL DEFAULT SYSDATETIME()
);
GO

-- BẢNG 13: Chi tiết phiếu xuất
CREATE TABLE inventory.GoodsIssueItems (
    ItemID    INT IDENTITY(1,1) PRIMARY KEY,
    IssueID   INT            NOT NULL REFERENCES inventory.GoodsIssues(IssueID),
    ProductID INT            NOT NULL,
    BatchID   INT            NULL REFERENCES inventory.StockBatches(BatchID),
    Quantity  DECIMAL(10,2)  NOT NULL,
    Unit      NVARCHAR(50)   NOT NULL,
    UnitPrice DECIMAL(18,2)  NOT NULL DEFAULT 0,
    Note      NVARCHAR(300)  NULL
);
GO
USE PLPSOFT_HOTEL_DB;
GO

-- BẢNG 14: Nhật ký thẻ kho (ghi MỌI biến động)
CREATE TABLE inventory.StockTransactions (
    TxID        BIGINT IDENTITY(1,1) PRIMARY KEY,
    WarehouseID INT            NOT NULL REFERENCES inventory.Warehouses(WarehouseID),
    ProductID   INT            NOT NULL,
    BatchID     INT            NULL REFERENCES inventory.StockBatches(BatchID),
    -- Loại giao dịch
    TxType      VARCHAR(20)    NOT NULL,
    -- IN_PURCHASE=nhập mua, OUT_ISSUE=xuất tiêu hao
    -- OUT_SALE=xuất bán Minibar, TRANSFER_IN/OUT=điều chuyển
    -- ADJ_IN/ADJ_OUT=điều chỉnh kiểm kê
    Quantity    DECIMAL(10,2)  NOT NULL, -- Dương=nhập, Âm=xuất
    BalanceAfter DECIMAL(10,2) NOT NULL, -- Tồn kho SAU giao dịch
    RefCode     VARCHAR(30)    NULL,     -- Mã phiếu tham chiếu
    RefID       INT            NULL,
    Note        NVARCHAR(300)  NULL,
    CreatedBy   INT            NOT NULL,
    CreatedAt   DATETIME2      NOT NULL DEFAULT SYSDATETIME()
);
GO

-- BẢNG 15: Phiếu kiểm kê
CREATE TABLE inventory.InventoryChecks (
    CheckID     INT IDENTITY(1,1) PRIMARY KEY,
    CheckCode   VARCHAR(30)    NOT NULL UNIQUE,
    WarehouseID INT            NOT NULL REFERENCES inventory.Warehouses(WarehouseID),
    CheckDate   DATE           NOT NULL DEFAULT GETDATE(),
    -- Trạng thái: DRAFT, CONFIRMED, ADJUSTED
    Status      VARCHAR(20)    NOT NULL DEFAULT 'DRAFT',
    Note        NVARCHAR(500)  NULL,
    CreatedBy   INT            NOT NULL,
    ConfirmedBy INT            NULL,
    ConfirmedAt DATETIME2      NULL,
    CreatedAt   DATETIME2      NOT NULL DEFAULT SYSDATETIME()
);
GO

-- BẢNG 16: Chi tiết kiểm kê
CREATE TABLE inventory.InventoryCheckItems (
    ItemID      INT IDENTITY(1,1) PRIMARY KEY,
    CheckID     INT            NOT NULL REFERENCES inventory.InventoryChecks(CheckID),
    ProductID   INT            NOT NULL,
    SystemQty   DECIMAL(10,2)  NOT NULL, -- Số hệ thống
    ActualQty   DECIMAL(10,2)  NULL,     -- Số thực tế (người kiểm điền vào)
    VarianceQty AS (ActualQty - SystemQty) PERSISTED, -- Tự tính chênh lệch
    Unit        NVARCHAR(50)   NOT NULL,
    Note        NVARCHAR(300)  NULL
);
GO
USE PLPSOFT_HOTEL_DB;
GO

-- Tìm lô hàng theo hạn sử dụng (dùng cho FIFO)
CREATE INDEX IX_Batches_Expiry 
ON inventory.StockBatches(WarehouseID, ProductID, ExpiryDate)
WHERE IsActive = 1;

-- Tìm kiếm thẻ kho nhanh
CREATE INDEX IX_StockTrans_Search 
ON inventory.StockTransactions(WarehouseID, ProductID, CreatedAt);

-- Cảnh báo tồn kho
CREATE INDEX IX_Balances_Alert 
ON inventory.StockBalances(WarehouseID, ProductID);
GO
