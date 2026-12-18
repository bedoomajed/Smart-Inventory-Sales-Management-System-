[README (1).md](https://github.com/user-attachments/files/36529888/README.1.md)
# Smart Inventory & Sales Management System

A complete inventory, sales and purchasing system built with **SQL Server** and a **Python Flask** web interface.
Every sale and purchase updates stock automatically, every stock movement is logged, and the critical business rules
(no overselling, invoices that cannot be altered) are enforced **inside the database**.

> Database Management course project.

<img width="1600" height="639" alt="docsdashboard" src="https://github.com/user-attachments/assets/55cdc94a-442a-4f7c-a309-08d100722628" />

---

## Features

- **Multi-item invoices** with a live total and a printable invoice page
- **Purchases from suppliers** that increase stock automatically
- **Dashboard**: total sales, invoice count, stock value, products to restock, best sellers, sales by month
- **Product management**: search, low-stock filter, stock status
- **Customers**: list with invoice count and total spent; walk-in (cash) sales supported
- **Stock log**: audit trail of every sale, purchase and manual adjustment
- **Role-based access**: Admin and Employee permissions
- **Immutable invoices**: sales and purchase items cannot be edited or deleted after creation

## Tech stack

| Layer | Technology |
|---|---|
| Database | Microsoft SQL Server (T-SQL) |
| Backend | Python 3.10+, Flask, pyodbc |
| Frontend | HTML, CSS, vanilla JavaScript (Jinja templates) |

## Project structure

```
.
├── database/
│   └── SMART_INVENTORY_V2.sql     # full schema, triggers, procedures, views, sample data, reports
├── app.py                         # Flask application (routes, auth, database access)
├── templates/                     # Jinja HTML templates
├── static/style.css               # styling
├── requirements.txt
├── run.bat                        # Windows launcher (edit the server name inside first)
└── README.md
```

## Database design

**10 tables**, normalized to **3NF**:

| Group | Tables |
|---|---|
| Master data | `Users`, `Categories`, `Suppliers`, `Customers`, `Products` |
| Sales | `Sales`, `SaleItems` |
| Purchases | `Purchases`, `PurchaseItems` |
| Audit | `StockLog` |

`SaleItems` and `PurchaseItems` are junction tables that resolve the many-to-many relationships between
invoices and products.

```mermaid
erDiagram
  USERS ||--o{ SALES : records
  USERS ||--o{ PURCHASES : records
  CUSTOMERS |o--o{ SALES : places
  SUPPLIERS ||--o{ PURCHASES : supplies
  SUPPLIERS ||--o{ PRODUCTS : provides
  CATEGORIES ||--o{ PRODUCTS : groups
  SALES ||--|{ SALEITEMS : contains
  PRODUCTS ||--o{ SALEITEMS : sold_in
  PURCHASES ||--|{ PURCHASEITEMS : contains
  PRODUCTS ||--o{ PURCHASEITEMS : bought_in
  PRODUCTS ||--o{ STOCKLOG : tracked_by
```

### Integrity and performance
- Primary and foreign keys on every table
- `UNIQUE`: usernames, invoice numbers, and customer phone/email (filtered indexes that allow empty values)
- `CHECK`: no negative stock, no negative prices, selling price not below cost, valid user roles, email format
- `Subtotal` is a persisted computed column; `UnitPrice` is stored per sale line so old invoices never change
- Indexes on foreign keys, `SaleDate` and `ProductName`

### Triggers (5)
| Trigger | Purpose |
|---|---|
| `trg_SaleItems_AfterInsert` | Check stock, deduct it, write to `StockLog`, recalculate the invoice total |
| `trg_PurchaseItems_AfterInsert` | Add stock, write to `StockLog`, recalculate the purchase total |
| `trg_Sales_PreventDelete` | Block deleting invoices |
| `trg_SaleItems_PreventChange` | Block editing or deleting sale items |
| `trg_PurchaseItems_PreventChange` | Block editing or deleting purchase items |

### Stored procedures (4)
| Procedure | Purpose |
|---|---|
| `sp_CreateSale` | Create an invoice with many items in one transaction (table-valued parameter, `TRY/CATCH`, row locking with `UPDLOCK, HOLDLOCK`) |
| `sp_CreatePurchase` | Record a supplier purchase with many items |
| `sp_AdjustStock` | Manual stock correction, logged in `StockLog` |
| `sp_GetInvoice` | Return an invoice header and its lines |

### Views (6)
`vw_ProductDetails`, `vw_LowStock`, `vw_SalesReport`, `vw_SaleDetails`, `vw_ProductProfit`, `vw_MonthlySales`

### Life of a sale
1. The cashier picks a customer and products; the total updates live.
2. Flask sends the items to `sp_CreateSale` as a table-valued parameter.
3. The procedure validates the input and starts a transaction.
4. Product rows are locked and stock is checked, so two sellers cannot oversell.
5. The invoice and its items are saved with the current prices.
6. The trigger deducts stock, logs the movement and sets the invoice total.
7. `COMMIT`, or `ROLLBACK` if anything fails. The user sees a clear error message.

## Getting started

### Prerequisites
- Python 3.10 or newer (the official build from python.org)
- SQL Server (Express edition is enough) and SQL Server Management Studio (SSMS)
- Microsoft ODBC Driver 17 or 18 for SQL Server

### 1. Create the database
Open `database/SMART_INVENTORY_V2.sql` in SSMS and execute it **once**.

> **Warning:** the script drops and recreates `SmartInventoryDB`. Running it again erases all data,
> and the sample sales are random, so figures differ on every run.

### 2. Install the app
```powershell
py -m venv venv
.\venv\Scripts\python.exe -m pip install -r requirements.txt
```

### 3. Configure the connection
Set these environment variables (PowerShell syntax):

```powershell
$env:DB_SERVER = "localhost\SQLEXPRESS"                 # your server name as shown in SSMS
$env:DB_DRIVER = "ODBC Driver 17 for SQL Server"        # or "ODBC Driver 18 for SQL Server"
# Only for SQL authentication (otherwise Windows authentication is used):
# $env:DB_USER = "sa"
# $env:DB_PASS = "your-password"
```

### 4. Run
```powershell
.\venv\Scripts\python.exe app.py
```
Open <http://127.0.0.1:5000>.

On Windows you can edit the server name in `run.bat` and double-click it instead.

### Demo accounts
| Username | Password | Role |
|---|---|---|
| `admin` | `1234` | Admin |
| `employee1` | `1234` | Employee |
| `employee2` | `1234` | Employee |

| Permission | Admin | Employee |
|---|:---:|:---:|
| Dashboard, products, customers, sales, invoices | ✔ | ✔ |
| Add products | ✔ | |
| Record purchases | ✔ | |
| View stock log | ✔ | |

## Security notes
- All queries use parameters, which protects against SQL injection.
- Demo users have the placeholder hash `DEMO_HASH` (password `1234`). `app.py` already verifies real
  hashes created with `werkzeug.security.generate_password_hash`; store those in production.
- Set a real `SECRET_KEY` environment variable and run with `debug=False` before exposing the app to a network.
- Do not commit passwords or connection strings to the repository.

## Troubleshooting

| Problem | Fix |
|---|---|
| `Data source name not found` | Wrong driver name. Use `ODBC Driver 17` or `18`, whichever is installed. |
| `Error Locating Server/Instance` | Wrong `DB_SERVER`. Copy the exact name from the SSMS connection window. |
| `Cannot open database "SmartInventoryDB"` | The SQL script has not been executed on this server yet. |
| `Login failed for user` | Use SQL authentication (`DB_USER`, `DB_PASS`) or fix Windows authentication. |
| `venv` has `bin` instead of `Scripts` | `python` points to MSYS2 Python. Use the official Python and create the venv with `py -m venv venv`. |

## Possible improvements
- Returns and refunds
- PDF and Excel reports
- Real password hashing for all users and cloud deployment
- Low-stock email alerts
- Automated tests



## License
<!-- Choose one, for example MIT -->
For educational use.
