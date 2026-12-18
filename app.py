"""Smart Inventory & Sales - Flask web interface for SQL Server (SmartInventoryDB)."""
import os
import re
from decimal import Decimal, InvalidOperation
from functools import wraps

import pyodbc
from flask import Flask, flash, redirect, render_template, request, session, url_for
from werkzeug.security import check_password_hash

app = Flask(__name__)
app.secret_key = os.environ.get("SECRET_KEY", "change-me-in-production")

DB_SERVER = os.environ.get("DB_SERVER", r"localhost\SQLEXPRESS")
DB_DRIVER = os.environ.get("DB_DRIVER", "ODBC Driver 17 for SQL Server")
DB_USER = os.environ.get("DB_USER")  # leave empty to use Windows authentication
DB_PASS = os.environ.get("DB_PASS", "")


def connect():
    auth = f"UID={DB_USER};PWD={DB_PASS};" if DB_USER else "Trusted_Connection=yes;"
    return pyodbc.connect(
        f"DRIVER={{{DB_DRIVER}}};SERVER={DB_SERVER};DATABASE=SmartInventoryDB;"
        f"{auth}TrustServerCertificate=yes;",
        autocommit=True,
    )


def query(sql, params=(), one=False):
    con = connect()
    try:
        cur = con.cursor()
        cur.execute(sql, params)
        if cur.description is None:
            return None
        cols = [c[0] for c in cur.description]
        rows = [dict(zip(cols, r)) for r in cur.fetchall()]
    finally:
        con.close()
    if one:
        return rows[0] if rows else None
    return rows


def db_error(e):
    """Extract the readable SQL Server / THROW message from a pyodbc error."""
    m = re.search(r"\[SQL Server\]([^(]*)", str(e))
    return m.group(1).strip() if m else "Database error: " + str(e)


def login_required(admin=False):
    def deco(f):
        @wraps(f)
        def wrapper(*a, **kw):
            if "uid" not in session:
                return redirect(url_for("login"))
            if admin and session.get("role") != "Admin":
                flash("This page is for administrators only.", "error")
                return redirect(url_for("dashboard"))
            return f(*a, **kw)
        return wrapper
    return deco


@app.template_filter("money")
def money(v):
    return f"{(v or 0):,.2f}"


@app.template_filter("dt")
def dt(v):
    return v.strftime("%Y-%m-%d %H:%M") if v else ""


# ---------------------------------------------------------------- auth
@app.route("/login", methods=["GET", "POST"])
def login():
    if request.method == "POST":
        u = query("SELECT * FROM Users WHERE Username = ? AND IsActive = 1",
                  (request.form["username"].strip(),), one=True)
        pw = request.form["password"]
        # Demo users in the SQL script have the placeholder hash 'DEMO_HASH' (password: 1234).
        ok = u and (pw == "1234" if u["PasswordHash"] == "DEMO_HASH"
                    else check_password_hash(u["PasswordHash"], pw))
        if ok:
            session.update(uid=u["UserID"], name=u["FullName"], role=u["Role"])
            return redirect(url_for("dashboard"))
        flash("Wrong username or password.", "error")
    return render_template("login.html")


@app.route("/logout")
def logout():
    session.clear()
    return redirect(url_for("login"))


# ----------------------------------------------------------- dashboard
@app.route("/")
@login_required()
def dashboard():
    stats = query("""
        SELECT (SELECT ISNULL(SUM(TotalAmount),0) FROM Sales) AS TotalSales,
               (SELECT COUNT(*) FROM Sales) AS Invoices,
               (SELECT COUNT(*) FROM vw_LowStock) AS LowStock,
               (SELECT ISNULL(SUM(Quantity*PurchasePrice),0) FROM Products) AS StockValue""", one=True)
    recent = query("SELECT TOP 8 * FROM vw_SalesReport ORDER BY SaleDate DESC")
    top = query("SELECT TOP 5 ProductName, UnitsSold, Revenue FROM vw_ProductProfit ORDER BY UnitsSold DESC")
    monthly = query("SELECT TOP 6 * FROM vw_MonthlySales ORDER BY SalesYear DESC, SalesMonth DESC")[::-1]
    peak = max([m["MonthlySales"] for m in monthly] or [1])
    return render_template("dashboard.html", stats=stats, recent=recent,
                           top=top, monthly=monthly, peak=peak)


# ------------------------------------------------------------ products
@app.route("/products", methods=["GET", "POST"])
@login_required()
def products():
    if request.method == "POST":
        if session["role"] != "Admin":
            flash("Only administrators can add products.", "error")
        else:
            f = request.form
            try:
                query("""INSERT INTO Products (ProductName, CategoryID, SupplierID,
                         PurchasePrice, SellingPrice, MinQuantity) VALUES (?,?,?,?,?,?)""",
                      (f["name"].strip(), int(f["category"]), int(f["supplier"]),
                       Decimal(f["buy"]), Decimal(f["sell"]), int(f["min"] or 5)))
                flash("Product added. Stock starts at 0 - record a purchase to add units.", "ok")
            except (pyodbc.Error, InvalidOperation, ValueError) as e:
                flash(db_error(e) if isinstance(e, pyodbc.Error) else "Check the numbers you entered.", "error")
        return redirect(url_for("products"))

    q = request.args.get("q", "").strip()
    low = request.args.get("low") == "1"
    sql = "SELECT * FROM vw_ProductDetails WHERE ProductName LIKE ?"
    if low:
        sql += " AND Quantity <= MinQuantity"
    rows = query(sql + " ORDER BY CategoryName, ProductName", (f"%{q}%",))
    cats = query("SELECT CategoryID, CategoryName FROM Categories ORDER BY CategoryName")
    sups = query("SELECT SupplierID, SupplierName FROM Suppliers ORDER BY SupplierName")
    return render_template("products.html", rows=rows, q=q, low=low, cats=cats, sups=sups)


# --------------------------------------------------------------- sales
def parse_items(form, price_field=None):
    """Read repeated product_id[] / qty[] (/ cost[]) fields, merging duplicate products."""
    ids, qtys = form.getlist("product_id"), form.getlist("qty")
    costs = form.getlist("cost") if price_field else [None] * len(ids)
    merged = {}
    for pid, q, c in zip(ids, qtys, costs):
        if not pid or not q:
            continue
        key = (int(pid), Decimal(c) if c else None)
        merged[key] = merged.get(key, 0) + int(q)
    return [(p, q, c) for (p, c), q in merged.items()]


@app.route("/sales")
@login_required()
def sales():
    return render_template("sales.html",
                           rows=query("SELECT TOP 200 * FROM vw_SalesReport ORDER BY SaleDate DESC"))


@app.route("/sales/new", methods=["GET", "POST"])
@login_required()
def sale_new():
    if request.method == "POST":
        try:
            items = parse_items(request.form)
            if not items:
                raise ValueError("Add at least one product.")
            cust = int(request.form["customer"]) if request.form["customer"] else None
            sql = ("SET NOCOUNT ON; DECLARE @Items dbo.SaleItemList; "
                   "INSERT INTO @Items (ProductID, Quantity) VALUES "
                   + ",".join(["(?,?)"] * len(items))
                   + "; EXEC sp_CreateSale @InvoiceNumber = NULL, @CustomerID = ?, @UserID = ?, @Items = @Items;")
            params = [v for p, q, _ in items for v in (p, q)] + [cust, session["uid"]]
            res = query(sql, params, one=True)
            flash(f"Invoice {res['InvoiceNumber']} saved - total {res['TotalAmount']:,.2f}", "ok")
            return redirect(url_for("invoice", sale_id=res["SaleID"]))
        except pyodbc.Error as e:
            flash(db_error(e), "error")
        except (ValueError, InvalidOperation) as e:
            flash(str(e) or "Check the values you entered.", "error")
    prods = query("SELECT ProductID, ProductName, SellingPrice, Quantity FROM Products "
                  "WHERE Quantity > 0 ORDER BY ProductName")
    custs = query("SELECT CustomerID, FullName FROM Customers ORDER BY FullName")
    return render_template("sale_new.html", prods=prods, custs=custs)


@app.route("/sales/<int:sale_id>")
@login_required()
def invoice(sale_id):
    head = query("SELECT * FROM vw_SalesReport WHERE SaleID = ?", (sale_id,), one=True)
    if not head:
        flash("Invoice not found.", "error")
        return redirect(url_for("sales"))
    lines = query("SELECT * FROM vw_SaleDetails WHERE SaleID = ?", (sale_id,))
    return render_template("invoice.html", head=head, lines=lines)


# ----------------------------------------------------------- purchases
@app.route("/purchases")
@login_required(admin=True)
def purchases():
    rows = query("""SELECT TOP 200 pu.PurchaseID, pu.PurchaseDate, s.SupplierName,
                           u.FullName AS EmployeeName, pu.TotalAmount
                    FROM Purchases pu
                    JOIN Suppliers s ON s.SupplierID = pu.SupplierID
                    JOIN Users u ON u.UserID = pu.UserID
                    ORDER BY pu.PurchaseDate DESC""")
    return render_template("purchases.html", rows=rows)


@app.route("/purchases/new", methods=["GET", "POST"])
@login_required(admin=True)
def purchase_new():
    if request.method == "POST":
        try:
            items = parse_items(request.form, price_field=True)
            if not items:
                raise ValueError("Add at least one product.")
            sql = ("SET NOCOUNT ON; DECLARE @Items dbo.PurchaseItemList; "
                   "INSERT INTO @Items (ProductID, Quantity, UnitCost) VALUES "
                   + ",".join(["(?,?,?)"] * len(items))
                   + "; EXEC sp_CreatePurchase @SupplierID = ?, @UserID = ?, @Items = @Items;")
            params = [v for p, q, c in items for v in (p, q, c)] + [int(request.form["supplier"]), session["uid"]]
            res = query(sql, params, one=True)
            flash(f"Purchase #{res['PurchaseID']} saved - stock updated (total {res['TotalAmount']:,.2f}).", "ok")
            return redirect(url_for("purchases"))
        except pyodbc.Error as e:
            flash(db_error(e), "error")
        except (ValueError, InvalidOperation) as e:
            flash(str(e) or "Check the values you entered.", "error")
    prods = query("SELECT ProductID, ProductName, PurchasePrice, Quantity FROM Products ORDER BY ProductName")
    sups = query("SELECT SupplierID, SupplierName FROM Suppliers ORDER BY SupplierName")
    return render_template("purchase_new.html", prods=prods, sups=sups)


# ----------------------------------------------------------- customers
@app.route("/customers", methods=["GET", "POST"])
@login_required()
def customers():
    if request.method == "POST":
        f = request.form
        try:
            query("INSERT INTO Customers (FullName, Phone, Email, Address) VALUES (?,?,?,?)",
                  (f["name"].strip(), f["phone"].strip() or None,
                   f["email"].strip() or None, f["address"].strip() or None))
            flash("Customer added.", "ok")
        except pyodbc.Error as e:
            msg = db_error(e)
            flash("That phone or email is already used by another customer."
                  if "UX_Customers" in str(e) else msg, "error")
        return redirect(url_for("customers"))
    rows = query("""SELECT c.CustomerID, c.FullName, c.Phone, c.Email, c.Address,
                           COUNT(s.SaleID) AS Invoices, ISNULL(SUM(s.TotalAmount),0) AS Spent
                    FROM Customers c LEFT JOIN Sales s ON s.CustomerID = c.CustomerID
                    GROUP BY c.CustomerID, c.FullName, c.Phone, c.Email, c.Address
                    ORDER BY Spent DESC""")
    return render_template("customers.html", rows=rows)


# ------------------------------------------------------------ stock log
@app.route("/stock-log")
@login_required(admin=True)
def stock_log():
    rows = query("""SELECT TOP 200 l.LoggedAt, p.ProductName, l.ChangeQty, l.QtyAfter, l.Reason, l.ReferenceID
                    FROM StockLog l JOIN Products p ON p.ProductID = l.ProductID
                    ORDER BY l.LoggedAt DESC, l.LogID DESC""")
    return render_template("stock_log.html", rows=rows)


if __name__ == "__main__":
    app.run(debug=True)
