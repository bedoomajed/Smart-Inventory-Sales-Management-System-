/* =====================================================
   SMART INVENTORY & SALES MANAGEMENT SYSTEM  (V2)
   Database : SQL Server
   Tables   : 10  (Users, Categories, Suppliers, Customers,
                   Products, Sales, SaleItems, Purchases,
                   PurchaseItems, StockLog)
   Features : Re-runnable script, multi-item invoices (TVP),
              Purchases cycle, Triggers, Audit log, Views,
              Reports, large sample data
   NOTE     : Run the whole script in SSMS (QUOTED_IDENTIFIER ON).
   ===================================================== */


/* =====================================================
   1. CREATE DATABASE (re-runnable: drops and recreates)
   ===================================================== */

USE master;
GO

IF DB_ID('SmartInventoryDB') IS NOT NULL
BEGIN
    ALTER DATABASE SmartInventoryDB SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE SmartInventoryDB;
END
GO

CREATE DATABASE SmartInventoryDB;
GO

USE SmartInventoryDB;
GO


/* =====================================================
   2. TABLES
   ===================================================== */

-- USERS
CREATE TABLE Users (
    UserID       INT IDENTITY(1,1) PRIMARY KEY,
    FullName     NVARCHAR(100) NOT NULL,
    Username     NVARCHAR(50)  NOT NULL UNIQUE,
    PasswordHash NVARCHAR(255) NOT NULL,   -- real hashing (e.g. bcrypt) is done in the application layer
    Role         NVARCHAR(20)  NOT NULL DEFAULT 'Employee',
    IsActive     BIT           NOT NULL DEFAULT 1,
    CreatedAt    DATETIME2     NOT NULL DEFAULT SYSDATETIME(),

    CONSTRAINT CK_Users_Role CHECK (Role IN ('Admin', 'Employee'))
);
GO

-- CATEGORIES
CREATE TABLE Categories (
    CategoryID   INT IDENTITY(1,1) PRIMARY KEY,
    CategoryName NVARCHAR(100) NOT NULL UNIQUE,
    Description  NVARCHAR(255)
);
GO

-- SUPPLIERS
CREATE TABLE Suppliers (
    SupplierID   INT IDENTITY(1,1) PRIMARY KEY,
    SupplierName NVARCHAR(100) NOT NULL,
    Phone        NVARCHAR(20),
    Email        NVARCHAR(100),
    Address      NVARCHAR(255),

    CONSTRAINT CK_Suppliers_Email CHECK (Email IS NULL OR Email LIKE '%_@_%._%')
);
GO

-- CUSTOMERS
CREATE TABLE Customers (
    CustomerID INT IDENTITY(1,1) PRIMARY KEY,
    FullName   NVARCHAR(100) NOT NULL,
    Phone      NVARCHAR(20),
    Email      NVARCHAR(100),
    Address    NVARCHAR(255),

    CONSTRAINT CK_Customers_Email CHECK (Email IS NULL OR Email LIKE '%_@_%._%')
);
GO

-- Unique only when the value is present (NULLs allowed many times)
CREATE UNIQUE INDEX UX_Customers_Phone ON Customers(Phone) WHERE Phone IS NOT NULL;
CREATE UNIQUE INDEX UX_Customers_Email ON Customers(Email) WHERE Email IS NOT NULL;
GO

-- PRODUCTS
CREATE TABLE Products (
    ProductID     INT IDENTITY(1,1) PRIMARY KEY,
    ProductName   NVARCHAR(150) NOT NULL,
    CategoryID    INT NOT NULL,
    SupplierID    INT NOT NULL,
    PurchasePrice DECIMAL(10,2) NOT NULL,
    SellingPrice  DECIMAL(10,2) NOT NULL,
    Quantity      INT NOT NULL DEFAULT 0,
    MinQuantity   INT NOT NULL DEFAULT 5,

    CONSTRAINT FK_Products_Categories FOREIGN KEY (CategoryID) REFERENCES Categories(CategoryID),
    CONSTRAINT FK_Products_Suppliers  FOREIGN KEY (SupplierID) REFERENCES Suppliers(SupplierID),

    CONSTRAINT CK_Products_PurchasePrice CHECK (PurchasePrice >= 0),
    CONSTRAINT CK_Products_SellingPrice  CHECK (SellingPrice >= 0),
    CONSTRAINT CK_Products_Quantity      CHECK (Quantity >= 0),
    CONSTRAINT CK_Products_MinQuantity   CHECK (MinQuantity >= 0),
    CONSTRAINT CK_Products_Margin        CHECK (SellingPrice >= PurchasePrice)
);
GO

-- SALES (CustomerID is NULL for walk-in / cash customers)
CREATE TABLE Sales (
    SaleID        INT IDENTITY(1,1) PRIMARY KEY,
    InvoiceNumber NVARCHAR(30) NOT NULL UNIQUE,
    CustomerID    INT NULL,
    UserID        INT NOT NULL,
    SaleDate      DATETIME2 NOT NULL DEFAULT SYSDATETIME(),
    TotalAmount   DECIMAL(12,2) NOT NULL DEFAULT 0,   -- maintained automatically by trigger

    CONSTRAINT FK_Sales_Customers FOREIGN KEY (CustomerID) REFERENCES Customers(CustomerID),
    CONSTRAINT FK_Sales_Users     FOREIGN KEY (UserID)     REFERENCES Users(UserID),
    CONSTRAINT CK_Sales_TotalAmount CHECK (TotalAmount >= 0)
);
GO

-- SALE ITEMS
CREATE TABLE SaleItems (
    SaleItemID INT IDENTITY(1,1) PRIMARY KEY,
    SaleID     INT NOT NULL,
    ProductID  INT NOT NULL,
    Quantity   INT NOT NULL,
    UnitPrice  DECIMAL(10,2) NOT NULL,
    Subtotal   AS (Quantity * UnitPrice) PERSISTED,

    CONSTRAINT FK_SaleItems_Sales    FOREIGN KEY (SaleID)    REFERENCES Sales(SaleID),
    CONSTRAINT FK_SaleItems_Products FOREIGN KEY (ProductID) REFERENCES Products(ProductID),
    CONSTRAINT CK_SaleItems_Quantity  CHECK (Quantity > 0),
    CONSTRAINT CK_SaleItems_UnitPrice CHECK (UnitPrice >= 0)
);
GO

-- PURCHASES (stock coming IN from suppliers)
CREATE TABLE Purchases (
    PurchaseID   INT IDENTITY(1,1) PRIMARY KEY,
    SupplierID   INT NOT NULL,
    UserID       INT NOT NULL,
    PurchaseDate DATETIME2 NOT NULL DEFAULT SYSDATETIME(),
    TotalAmount  DECIMAL(12,2) NOT NULL DEFAULT 0,   -- maintained automatically by trigger

    CONSTRAINT FK_Purchases_Suppliers FOREIGN KEY (SupplierID) REFERENCES Suppliers(SupplierID),
    CONSTRAINT FK_Purchases_Users     FOREIGN KEY (UserID)     REFERENCES Users(UserID),
    CONSTRAINT CK_Purchases_TotalAmount CHECK (TotalAmount >= 0)
);
GO

-- PURCHASE ITEMS
CREATE TABLE PurchaseItems (
    PurchaseItemID INT IDENTITY(1,1) PRIMARY KEY,
    PurchaseID     INT NOT NULL,
    ProductID      INT NOT NULL,
    Quantity       INT NOT NULL,
    UnitCost       DECIMAL(10,2) NOT NULL,
    Subtotal       AS (Quantity * UnitCost) PERSISTED,

    CONSTRAINT FK_PurchaseItems_Purchases FOREIGN KEY (PurchaseID) REFERENCES Purchases(PurchaseID),
    CONSTRAINT FK_PurchaseItems_Products  FOREIGN KEY (ProductID)  REFERENCES Products(ProductID),
    CONSTRAINT CK_PurchaseItems_Quantity CHECK (Quantity > 0),
    CONSTRAINT CK_PurchaseItems_UnitCost CHECK (UnitCost >= 0)
);
GO

-- STOCK LOG (audit trail of every stock movement)
CREATE TABLE StockLog (
    LogID       INT IDENTITY(1,1) PRIMARY KEY,
    ProductID   INT NOT NULL,
    ChangeQty   INT NOT NULL,              -- negative = stock out, positive = stock in
    QtyAfter    INT NOT NULL,
    Reason      NVARCHAR(20) NOT NULL,
    ReferenceID INT NULL,                  -- SaleID / PurchaseID depending on Reason
    LoggedAt    DATETIME2 NOT NULL DEFAULT SYSDATETIME(),

    CONSTRAINT FK_StockLog_Products FOREIGN KEY (ProductID) REFERENCES Products(ProductID),
    CONSTRAINT CK_StockLog_Reason CHECK (Reason IN ('SALE', 'PURCHASE', 'ADJUSTMENT'))
);
GO

-- Sequence used to auto-generate invoice numbers
CREATE SEQUENCE seq_InvoiceNumber START WITH 1001 INCREMENT BY 1;
GO


/* =====================================================
   3. INDEXES
   ===================================================== */

CREATE INDEX IX_Products_ProductName ON Products(ProductName);
CREATE INDEX IX_Products_CategoryID  ON Products(CategoryID);
CREATE INDEX IX_Products_SupplierID  ON Products(SupplierID);

CREATE INDEX IX_Sales_SaleDate   ON Sales(SaleDate);
CREATE INDEX IX_Sales_CustomerID ON Sales(CustomerID);
CREATE INDEX IX_Sales_UserID     ON Sales(UserID);

CREATE INDEX IX_SaleItems_SaleID    ON SaleItems(SaleID);
CREATE INDEX IX_SaleItems_ProductID ON SaleItems(ProductID);

CREATE INDEX IX_Purchases_SupplierID   ON Purchases(SupplierID);
CREATE INDEX IX_Purchases_PurchaseDate ON Purchases(PurchaseDate);
CREATE INDEX IX_PurchaseItems_PurchaseID ON PurchaseItems(PurchaseID);
CREATE INDEX IX_PurchaseItems_ProductID  ON PurchaseItems(ProductID);

CREATE INDEX IX_StockLog_ProductID ON StockLog(ProductID, LoggedAt);
GO


/* =====================================================
   4. TABLE TYPES (for sending many items in one call)
   ===================================================== */

CREATE TYPE dbo.SaleItemList AS TABLE (
    ProductID INT NOT NULL,
    Quantity  INT NOT NULL
);
GO

CREATE TYPE dbo.PurchaseItemList AS TABLE (
    ProductID INT NOT NULL,
    Quantity  INT NOT NULL,
    UnitCost  DECIMAL(10,2) NOT NULL
);
GO


/* =====================================================
   5. TRIGGERS
   ===================================================== */

-- 5.1 After sale items are inserted:
--     check stock, deduct it, log it, and recalculate the invoice total
CREATE TRIGGER trg_SaleItems_AfterInsert
ON SaleItems
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    -- Not enough stock for one of the products?
    IF EXISTS (
        SELECT 1
        FROM (SELECT ProductID, SUM(Quantity) AS Qty FROM inserted GROUP BY ProductID) i
        INNER JOIN Products p ON p.ProductID = i.ProductID
        WHERE p.Quantity < i.Qty
    )
    BEGIN
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW 50010, 'Insufficient stock for one or more products.', 1;
    END

    -- Deduct stock
    UPDATE p
    SET p.Quantity = p.Quantity - i.Qty
    FROM Products p
    INNER JOIN (SELECT ProductID, SUM(Quantity) AS Qty FROM inserted GROUP BY ProductID) i
        ON p.ProductID = i.ProductID;

    -- Audit log
    INSERT INTO StockLog (ProductID, ChangeQty, QtyAfter, Reason, ReferenceID)
    SELECT i.ProductID, -i.Qty, p.Quantity, 'SALE', i.SaleID
    FROM (SELECT SaleID, ProductID, SUM(Quantity) AS Qty
          FROM inserted GROUP BY SaleID, ProductID) i
    INNER JOIN Products p ON p.ProductID = i.ProductID;

    -- Recalculate invoice totals
    UPDATE s
    SET s.TotalAmount = t.Total
    FROM Sales s
    INNER JOIN (
        SELECT SaleID, SUM(Subtotal) AS Total
        FROM SaleItems
        WHERE SaleID IN (SELECT SaleID FROM inserted)
        GROUP BY SaleID
    ) t ON s.SaleID = t.SaleID;
END;
GO

-- 5.2 After purchase items are inserted:
--     increase stock, log it, and recalculate the purchase total
CREATE TRIGGER trg_PurchaseItems_AfterInsert
ON PurchaseItems
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    UPDATE p
    SET p.Quantity = p.Quantity + i.Qty
    FROM Products p
    INNER JOIN (SELECT ProductID, SUM(Quantity) AS Qty FROM inserted GROUP BY ProductID) i
        ON p.ProductID = i.ProductID;

    INSERT INTO StockLog (ProductID, ChangeQty, QtyAfter, Reason, ReferenceID)
    SELECT i.ProductID, i.Qty, p.Quantity, 'PURCHASE', i.PurchaseID
    FROM (SELECT PurchaseID, ProductID, SUM(Quantity) AS Qty
          FROM inserted GROUP BY PurchaseID, ProductID) i
    INNER JOIN Products p ON p.ProductID = i.ProductID;

    UPDATE pu
    SET pu.TotalAmount = t.Total
    FROM Purchases pu
    INNER JOIN (
        SELECT PurchaseID, SUM(Subtotal) AS Total
        FROM PurchaseItems
        WHERE PurchaseID IN (SELECT PurchaseID FROM inserted)
        GROUP BY PurchaseID
    ) t ON pu.PurchaseID = t.PurchaseID;
END;
GO

-- 5.3 Protect finished invoices from deletion / modification
CREATE TRIGGER trg_Sales_PreventDelete
ON Sales
INSTEAD OF DELETE
AS
BEGIN
    THROW 50020, 'Invoices cannot be deleted.', 1;
END;
GO

CREATE TRIGGER trg_SaleItems_PreventChange
ON SaleItems
INSTEAD OF UPDATE, DELETE
AS
BEGIN
    THROW 50021, 'Sale items cannot be modified or deleted after creation.', 1;
END;
GO

CREATE TRIGGER trg_PurchaseItems_PreventChange
ON PurchaseItems
INSTEAD OF UPDATE, DELETE
AS
BEGIN
    THROW 50022, 'Purchase items cannot be modified or deleted after creation.', 1;
END;
GO


/* =====================================================
   6. SAMPLE DATA - MASTER TABLES
   ===================================================== */

INSERT INTO Users (FullName, Username, PasswordHash, Role) VALUES
('Admin User',     'admin',     'DEMO_HASH', 'Admin'),
('Sales Employee', 'employee1', 'DEMO_HASH', 'Employee'),
('Mona Samir',     'employee2', 'DEMO_HASH', 'Employee');

INSERT INTO Categories (CategoryName, Description) VALUES
('Electronics',      'Electronic Devices'),
('Accessories',      'Computer Accessories'),
('Office Equipment', 'Office Products'),
('Networking',       'Network Devices and Cables');

INSERT INTO Suppliers (SupplierName, Phone, Email, Address) VALUES
('Tech Supplier',      '01012345678', 'tech@example.com',   'Cairo'),
('Global Electronics', '01098765432', 'global@example.com', 'Giza'),
('Nile Trading',       '01055555555', 'nile@example.com',   'Alexandria');

INSERT INTO Customers (FullName, Phone, Email, Address) VALUES
('Ahmed Mohamed',  '01011111111', 'ahmed@example.com',  'Cairo'),
('Omar Ali',       '01022222222', 'omar@example.com',   'Mansoura'),
('Mohamed Hassan', '01033333333', 'mohamed@example.com','Giza'),
('Sara Ibrahim',   '01044444444', 'sara@example.com',   'Cairo'),
('Nour Khaled',    '01055550001', 'nour@example.com',   'Alexandria'),
('Youssef Adel',   '01055550002', 'youssef@example.com','Tanta'),
('Mariam Tarek',   '01055550003', 'mariam@example.com', 'Cairo'),
('Hassan Mahmoud', '01055550004', 'hassan@example.com', 'Giza'),
('Laila Fathy',    '01055550005', 'laila@example.com',  'Aswan'),
('Karim Samy',     '01055550006', 'karim@example.com',  'Cairo'),
('Dina Ashraf',    '01055550007', 'dina@example.com',   'Mansoura'),
('Tamer Nabil',    '01055550008', 'tamer@example.com',  'Suez'),
('Hana Walid',     '01055550009', 'hana@example.com',   'Cairo'),
('Ali Gamal',      '01055550010', 'aligamal@example.com','Giza'),
('Rania Salah',    '01055550011', 'rania@example.com',  'Alexandria'),
('Mostafa Reda',   '01055550012', 'mostafa@example.com','Cairo'),
('Heba Osama',     '01055550013', 'heba@example.com',   'Tanta'),
('Ziad Hesham',    '01055550014', 'ziad@example.com',   'Giza'),
('Salma Yasser',   '01055550015', 'salma@example.com',  'Cairo'),
('Khaled Ezzat',   '01055550016', 'khaled@example.com', 'Port Said');

-- Products start with Quantity = 0; stock arrives through Purchases below
INSERT INTO Products (ProductName, CategoryID, SupplierID, PurchasePrice, SellingPrice, MinQuantity) VALUES
('Laptop',              1, 1, 15000, 18000, 5),
('Gaming Laptop',       1, 1, 25000, 29500, 3),
('Tablet',              1, 2,  6000,  7500, 5),
('Smartphone',          1, 2,  9000, 11000, 5),
('Monitor 24 inch',     1, 2,  3000,  3800, 5),
('Monitor 27 inch',     1, 3,  4500,  5600, 3),
('Smart TV 43 inch',    1, 3,  8000,  9800, 3),
('Headphones',          1, 2,   500,   800, 10),
('Bluetooth Speaker',   1, 3,   600,   950, 8),
('Power Bank',          1, 1,   350,   550, 10),
('Mouse',               2, 1,   200,   350, 10),
('Wireless Mouse',      2, 1,   300,   480, 10),
('Keyboard',            2, 2,   400,   600, 10),
('Mechanical Keyboard', 2, 3,   900,  1300, 5),
('Webcam',              2, 3,   450,   700, 8),
('USB Flash 32GB',      2, 1,   120,   200, 20),
('External HDD 1TB',    2, 2,  1100,  1500, 8),
('SSD 512GB',           2, 3,  1200,  1650, 8),
('Laptop Bag',          2, 1,   250,   420, 10),
('HDMI Cable',          2, 2,    60,   110, 20),
('Printer',             3, 1,  2500,  3200, 3),
('Scanner',             3, 2,  2200,  2900, 3),
('Printer Ink',         3, 1,   300,   450, 15),
('A4 Paper Pack',       3, 3,   120,   175, 30),
('Office Chair',        3, 3,  1800,  2500, 4),
('Desk Lamp',           3, 2,   150,   260, 10),
('Stapler',             3, 1,    40,    75, 20),
('Whiteboard',          3, 3,   500,   780, 5),
('Router',              4, 2,   700,  1000, 8),
('Network Switch',      4, 3,   600,   900, 6),
('WiFi Extender',       4, 1,   350,   550, 8),
('Network Cable',       4, 2,    80,   140, 25);
GO


/* =====================================================
   7. VIEWS
   ===================================================== */

CREATE OR ALTER VIEW vw_ProductDetails
AS
SELECT
    p.ProductID, p.ProductName, c.CategoryName, s.SupplierName,
    p.PurchasePrice, p.SellingPrice, p.Quantity, p.MinQuantity
FROM Products p
INNER JOIN Categories c ON p.CategoryID = c.CategoryID
INNER JOIN Suppliers  s ON p.SupplierID = s.SupplierID;
GO

CREATE OR ALTER VIEW vw_LowStock
AS
SELECT ProductID, ProductName, Quantity, MinQuantity,
       (MinQuantity - Quantity) AS Shortage
FROM Products
WHERE Quantity <= MinQuantity;
GO

CREATE OR ALTER VIEW vw_SalesReport
AS
SELECT
    s.SaleID, s.InvoiceNumber, s.SaleDate,
    ISNULL(c.FullName, 'Walk-in Customer') AS CustomerName,
    u.FullName AS EmployeeName,
    s.TotalAmount
FROM Sales s
LEFT JOIN Customers c ON s.CustomerID = c.CustomerID
INNER JOIN Users u    ON s.UserID = u.UserID;
GO

CREATE OR ALTER VIEW vw_SaleDetails
AS
SELECT
    s.SaleID, s.InvoiceNumber, s.SaleDate,
    p.ProductName, si.Quantity, si.UnitPrice, si.Subtotal
FROM SaleItems si
INNER JOIN Sales s    ON si.SaleID = s.SaleID
INNER JOIN Products p ON si.ProductID = p.ProductID;
GO

CREATE OR ALTER VIEW vw_ProductProfit
AS
-- Profit uses the current PurchasePrice as the cost estimate
SELECT
    p.ProductID, p.ProductName,
    SUM(si.Quantity) AS UnitsSold,
    SUM(si.Subtotal) AS Revenue,
    SUM(si.Quantity * p.PurchasePrice) AS Cost,
    SUM(si.Subtotal) - SUM(si.Quantity * p.PurchasePrice) AS Profit
FROM SaleItems si
INNER JOIN Products p ON si.ProductID = p.ProductID
GROUP BY p.ProductID, p.ProductName;
GO

CREATE OR ALTER VIEW vw_MonthlySales
AS
SELECT
    YEAR(SaleDate)  AS SalesYear,
    MONTH(SaleDate) AS SalesMonth,
    COUNT(*)        AS InvoiceCount,
    SUM(TotalAmount) AS MonthlySales
FROM Sales
GROUP BY YEAR(SaleDate), MONTH(SaleDate);
GO


/* =====================================================
   8. STORED PROCEDURES
   ===================================================== */

-- 8.1 Create a sale with MANY items in one invoice
CREATE OR ALTER PROCEDURE sp_CreateSale
    @InvoiceNumber NVARCHAR(30) = NULL,       -- NULL = auto-generate
    @CustomerID    INT = NULL,                -- NULL = walk-in customer
    @UserID        INT,
    @Items         dbo.SaleItemList READONLY
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        IF NOT EXISTS (SELECT 1 FROM @Items)
            THROW 50001, 'Invoice must contain at least one item.', 1;

        IF EXISTS (SELECT 1 FROM @Items WHERE Quantity <= 0)
            THROW 50002, 'Quantity must be greater than zero.', 1;

        IF @CustomerID IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM Customers WHERE CustomerID = @CustomerID)
            THROW 50003, 'Customer does not exist.', 1;

        IF NOT EXISTS (SELECT 1 FROM Users WHERE UserID = @UserID AND IsActive = 1)
            THROW 50004, 'User does not exist or is inactive.', 1;

        IF EXISTS (
            SELECT 1 FROM @Items i
            LEFT JOIN Products p ON p.ProductID = i.ProductID
            WHERE p.ProductID IS NULL
        )
            THROW 50005, 'One or more products do not exist.', 1;

        BEGIN TRANSACTION;

        -- Lock the product rows and check stock to prevent overselling
        IF EXISTS (
            SELECT 1
            FROM (SELECT ProductID, SUM(Quantity) AS Qty FROM @Items GROUP BY ProductID) i
            INNER JOIN Products p WITH (UPDLOCK, HOLDLOCK) ON p.ProductID = i.ProductID
            WHERE p.Quantity < i.Qty
        )
            THROW 50006, 'Insufficient stock for one or more products.', 1;

        IF @InvoiceNumber IS NULL
        BEGIN
            DECLARE @Seq INT = NEXT VALUE FOR seq_InvoiceNumber;
            SET @InvoiceNumber = 'INV-' + CAST(@Seq AS NVARCHAR(10));
        END

        INSERT INTO Sales (InvoiceNumber, CustomerID, UserID)
        VALUES (@InvoiceNumber, @CustomerID, @UserID);

        DECLARE @SaleID INT = SCOPE_IDENTITY();

        -- Price is taken from Products (never trusted from the caller).
        -- The trigger deducts stock, writes the log and sets the total.
        INSERT INTO SaleItems (SaleID, ProductID, Quantity, UnitPrice)
        SELECT @SaleID, i.ProductID, i.Quantity, p.SellingPrice
        FROM @Items i
        INNER JOIN Products p ON p.ProductID = i.ProductID;

        COMMIT TRANSACTION;

        SELECT SaleID, InvoiceNumber, TotalAmount, 'Sale completed successfully' AS Message
        FROM Sales WHERE SaleID = @SaleID;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- 8.2 Create a purchase (stock IN) with many items
CREATE OR ALTER PROCEDURE sp_CreatePurchase
    @SupplierID INT,
    @UserID     INT,
    @Items      dbo.PurchaseItemList READONLY
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        IF NOT EXISTS (SELECT 1 FROM @Items)
            THROW 50030, 'Purchase must contain at least one item.', 1;

        IF EXISTS (SELECT 1 FROM @Items WHERE Quantity <= 0)
            THROW 50031, 'Quantity must be greater than zero.', 1;

        IF NOT EXISTS (SELECT 1 FROM Suppliers WHERE SupplierID = @SupplierID)
            THROW 50032, 'Supplier does not exist.', 1;

        IF NOT EXISTS (SELECT 1 FROM Users WHERE UserID = @UserID AND IsActive = 1)
            THROW 50033, 'User does not exist or is inactive.', 1;

        IF EXISTS (
            SELECT 1 FROM @Items i
            LEFT JOIN Products p ON p.ProductID = i.ProductID
            WHERE p.ProductID IS NULL
        )
            THROW 50034, 'One or more products do not exist.', 1;

        BEGIN TRANSACTION;

        INSERT INTO Purchases (SupplierID, UserID) VALUES (@SupplierID, @UserID);
        DECLARE @PurchaseID INT = SCOPE_IDENTITY();

        INSERT INTO PurchaseItems (PurchaseID, ProductID, Quantity, UnitCost)
        SELECT @PurchaseID, ProductID, Quantity, UnitCost FROM @Items;

        COMMIT TRANSACTION;

        SELECT PurchaseID, TotalAmount, 'Purchase completed successfully' AS Message
        FROM Purchases WHERE PurchaseID = @PurchaseID;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- 8.3 Manual stock adjustment (damaged / lost / stock count)
CREATE OR ALTER PROCEDURE sp_AdjustStock
    @ProductID INT,
    @NewQuantity INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @NewQuantity < 0
        THROW 50040, 'Quantity cannot be negative.', 1;

    BEGIN TRANSACTION;

    DECLARE @Old INT;
    SELECT @Old = Quantity FROM Products WITH (UPDLOCK) WHERE ProductID = @ProductID;

    IF @Old IS NULL
    BEGIN
        ROLLBACK TRANSACTION;
        THROW 50041, 'Product does not exist.', 1;
    END

    UPDATE Products SET Quantity = @NewQuantity WHERE ProductID = @ProductID;

    INSERT INTO StockLog (ProductID, ChangeQty, QtyAfter, Reason)
    VALUES (@ProductID, @NewQuantity - @Old, @NewQuantity, 'ADJUSTMENT');

    COMMIT TRANSACTION;
END;
GO

-- 8.4 Print one invoice (header + lines)
CREATE OR ALTER PROCEDURE sp_GetInvoice
    @InvoiceNumber NVARCHAR(30)
AS
BEGIN
    SET NOCOUNT ON;

    SELECT * FROM vw_SalesReport WHERE InvoiceNumber = @InvoiceNumber;

    SELECT ProductName, Quantity, UnitPrice, Subtotal
    FROM vw_SaleDetails
    WHERE InvoiceNumber = @InvoiceNumber;
END;
GO


/* =====================================================
   9. SAMPLE DATA - TRANSACTIONS
   ===================================================== */

-- 9.1 Initial stock: one purchase per supplier (100 units of each product)
DECLARE @SupplierID INT = 1;
WHILE @SupplierID <= 3
BEGIN
    DECLARE @PItems dbo.PurchaseItemList;

    INSERT INTO @PItems (ProductID, Quantity, UnitCost)
    SELECT ProductID, 100, PurchasePrice
    FROM Products
    WHERE SupplierID = @SupplierID;

    EXEC sp_CreatePurchase @SupplierID = @SupplierID, @UserID = 1, @Items = @PItems;

    DELETE FROM @PItems;
    SET @SupplierID += 1;
END
GO

-- 9.2 About 250 random sales over the last 180 days (1 to 3 different products each)
DECLARE @i INT = 1, @SaleID INT, @ItemCount INT, @CustID INT, @UserID INT;

WHILE @i <= 250
BEGIN
    SET @ItemCount = 1 + ABS(CHECKSUM(NEWID())) % 3;
    SET @UserID    = 2 + ABS(CHECKSUM(NEWID())) % 2;                 -- employee1 or employee2
    SET @CustID    = CASE WHEN ABS(CHECKSUM(NEWID())) % 10 = 0       -- ~10% walk-in customers
                          THEN NULL
                          ELSE 1 + ABS(CHECKSUM(NEWID())) % 20 END;

    DECLARE @Seq INT = NEXT VALUE FOR seq_InvoiceNumber;

    INSERT INTO Sales (InvoiceNumber, CustomerID, UserID, SaleDate)
    VALUES ('INV-' + CAST(@Seq AS NVARCHAR(10)),
            @CustID, @UserID,
            DATEADD(MINUTE, -(ABS(CHECKSUM(NEWID())) % (180 * 24 * 60)), SYSDATETIME()));

    SET @SaleID = SCOPE_IDENTITY();

    INSERT INTO SaleItems (SaleID, ProductID, Quantity, UnitPrice)
    SELECT TOP (@ItemCount)
           @SaleID, ProductID, 1 + ABS(CHECKSUM(NEWID())) % 3, SellingPrice
    FROM Products
    ORDER BY NEWID();

    SET @i += 1;
END
GO

-- 9.3 Make a few products low on stock so the LowStock view has data
EXEC sp_AdjustStock @ProductID = 2,  @NewQuantity = 2;
EXEC sp_AdjustStock @ProductID = 21, @NewQuantity = 3;
EXEC sp_AdjustStock @ProductID = 27, @NewQuantity = 10;
GO


/* =====================================================
   10. DEMO: CREATE A NEW INVOICE WITH 3 PRODUCTS
   ===================================================== */

DECLARE @Items dbo.SaleItemList;
INSERT INTO @Items (ProductID, Quantity) VALUES (1, 1), (11, 2), (13, 1);

EXEC sp_CreateSale @CustomerID = 1, @UserID = 2, @Items = @Items;
GO

-- Test that the safety rules work (each one should raise an error):
-- 1) Selling more than the stock:
--    DECLARE @T dbo.SaleItemList; INSERT @T VALUES (2, 999);
--    EXEC sp_CreateSale @CustomerID = 1, @UserID = 2, @Items = @T;
-- 2) Deleting an invoice:
--    DELETE FROM Sales WHERE SaleID = 1;
-- 3) Changing a sale item:
--    UPDATE SaleItems SET Quantity = 50 WHERE SaleItemID = 1;
GO


/* =====================================================
   11. REPORTS
   ===================================================== */

-- All products with category and supplier
SELECT * FROM vw_ProductDetails ORDER BY CategoryName, ProductName;

-- Products that need restocking
SELECT * FROM vw_LowStock ORDER BY Shortage DESC;

-- Latest 20 invoices
SELECT TOP 20 * FROM vw_SalesReport ORDER BY SaleDate DESC;

-- Total sales / purchases / number of products
SELECT
    (SELECT SUM(TotalAmount) FROM Sales)     AS TotalSales,
    (SELECT SUM(TotalAmount) FROM Purchases) AS TotalPurchases,
    (SELECT COUNT(*) FROM Products)          AS TotalProducts;

-- Best selling products
SELECT TOP 10 ProductName, UnitsSold, Revenue
FROM vw_ProductProfit
ORDER BY UnitsSold DESC;

-- Most profitable products
SELECT TOP 10 ProductName, Revenue, Cost, Profit
FROM vw_ProductProfit
ORDER BY Profit DESC;

-- Monthly sales
SELECT * FROM vw_MonthlySales ORDER BY SalesYear, SalesMonth;

-- Top 5 customers by spending
SELECT TOP 5
    c.FullName, COUNT(*) AS Invoices, SUM(s.TotalAmount) AS TotalSpent
FROM Sales s
INNER JOIN Customers c ON s.CustomerID = c.CustomerID
GROUP BY c.FullName
ORDER BY TotalSpent DESC;

-- Sales per employee
SELECT u.FullName, COUNT(*) AS Invoices, SUM(s.TotalAmount) AS TotalSales
FROM Sales s
INNER JOIN Users u ON s.UserID = u.UserID
GROUP BY u.FullName
ORDER BY TotalSales DESC;

-- Sales per category
SELECT c.CategoryName, SUM(si.Subtotal) AS Revenue
FROM SaleItems si
INNER JOIN Products p   ON si.ProductID = p.ProductID
INNER JOIN Categories c ON p.CategoryID = c.CategoryID
GROUP BY c.CategoryName
ORDER BY Revenue DESC;

-- Current inventory value (at cost)
SELECT SUM(Quantity * PurchasePrice) AS InventoryValue FROM Products;

-- Stock movement history for one product
SELECT TOP 20 * FROM StockLog WHERE ProductID = 1 ORDER BY LoggedAt DESC;

-- Print the demo invoice
-- EXEC sp_GetInvoice @InvoiceNumber = 'INV-1251';
GO


/* =====================================================
   END OF DATABASE SCRIPT
   ===================================================== */
