from datetime import datetime, date
import logging

logger = logging.getLogger(__name__)

def calculate_days_between(date1, date2):
    """Helper to find difference in days between two dates (datetime or date)."""
    if isinstance(date1, datetime):
        date1 = date1.date()
    if isinstance(date2, datetime):
        date2 = date2.date()
    return (date2 - date1).days

def calculate_interest_for_loan(loan, payments, calculation_date=None):
    """
    Calculates interest accrued for a single loan up to calculation_date,
    taking into account the chronological sequence of payments (reducing principal).
    
    loan parameter structure:
    {
        "principal": float,
        "remaining_principal": float,
        "type": "lent" | "borrowed",
        "interest_rate": float,       # percentage
        "interest_type": "monthly_simple" | "annual_simple" | "flat",
        "start_date": datetime / string (ISO format) or "date",
        "status": "active" | "closed"
    }
    
    payments: list of payment dictionaries:
    [
        {
            "amount": float,
            "payment_date": datetime / string (ISO format) or "date"
        }
    ]
    """
    status = loan.get("status", "active")
    start_date = loan.get("start_date") or loan.get("date")
    if isinstance(start_date, str):
        try:
            start_date = datetime.fromisoformat(start_date.replace("Z", "+00:00"))
        except ValueError:
            start_date = datetime.strptime(start_date[:10], "%Y-%m-%d")
            
    if not calculation_date:
        calculation_date = datetime.utcnow()
    elif isinstance(calculation_date, str):
        try:
            calculation_date = datetime.fromisoformat(calculation_date.replace("Z", "+00:00"))
        except ValueError:
            calculation_date = datetime.strptime(calculation_date[:10], "%Y-%m-%d")

    # Sort payments chronologically
    valid_payments = []
    for pm in payments:
        pm_date = pm.get("payment_date") or pm.get("date") or pm.get("created_at")
        if isinstance(pm_date, str):
            try:
                pm_date = datetime.fromisoformat(pm_date.replace("Z", "+00:00"))
            except ValueError:
                pm_date = datetime.strptime(pm_date[:10], "%Y-%m-%d")
        
        # Check if the payment date has tzinfo, if so strip or make start_date/calculation_date tz-aware.
        # Let's make all datetimes naive to prevent tz-naive and tz-aware comparison errors.
        if pm_date and pm_date.tzinfo:
            pm_date = pm_date.replace(tzinfo=None)
            
        valid_payments.append({
            "amount": float(pm.get("amount", 0)),
            "date": pm_date
        })
        
    if start_date and start_date.tzinfo:
        start_date = start_date.replace(tzinfo=None)
    if calculation_date and calculation_date.tzinfo:
        calculation_date = calculation_date.replace(tzinfo=None)
        
    valid_payments.sort(key=lambda x: x["date"])

    rate = float(loan.get("interest_rate", 0.0))
    interest_type = loan.get("interest_type", "monthly_simple")
    initial_principal = float(loan.get("principal", loan.get("amount", 0.0)))

    if interest_type == "flat":
        # Flat interest is calculated once on initial principal
        interest = initial_principal * (rate / 100.0)
        return round(interest, 2)

    total_interest = 0.0
    current_date = start_date
    current_principal = initial_principal

    for pm in valid_payments:
        pm_date = pm["date"]
        # Only consider payments after the start date and up to calculation date
        if pm_date < start_date:
            continue
        if pm_date > calculation_date:
            break
            
        days_elapsed = calculate_days_between(current_date, pm_date)
        if days_elapsed > 0 and current_principal > 0:
            if interest_type == "monthly_simple":
                interval_interest = current_principal * (rate / 100.0) * (days_elapsed / 30.0)
            elif interest_type == "annual_simple":
                interval_interest = current_principal * (rate / 100.0) * (days_elapsed / 365.0)
            else:
                interval_interest = 0.0
            total_interest += interval_interest

        current_date = pm_date
        current_principal -= pm["amount"]
        if current_principal < 0:
            current_principal = 0.0

    # Calculate interest for the final interval from last payment to calculation_date
    if calculation_date > current_date and current_principal > 0:
        days_elapsed = calculate_days_between(current_date, calculation_date)
        if days_elapsed > 0:
            if interest_type == "monthly_simple":
                interval_interest = current_principal * (rate / 100.0) * (days_elapsed / 30.0)
            elif interest_type == "annual_simple":
                interval_interest = current_principal * (rate / 100.0) * (days_elapsed / 365.0)
            else:
                interval_interest = 0.0
            total_interest += interval_interest

    return round(total_interest, 2)

# Keep a legacy compatibility mapping function for backward compatibility with tests/existing calls
def calculate_interest_for_transaction(tx, calculation_date=None):
    """Legacy wrapper mapping transaction structure to calculate_interest_for_loan."""
    return calculate_interest_for_loan(tx, [], calculation_date)

def calculate_party_summary_legacy(transactions, calculation_date=None):
    """Legacy wrapper for flat transactions logic."""
    if not calculation_date:
        calculation_date = datetime.utcnow()
        
    total_receivable_principal = 0.0
    total_payable_principal = 0.0
    total_receivable_interest = 0.0
    total_payable_interest = 0.0
    
    for tx in transactions:
        tx_type = tx.get("type", "lent")
        remaining = float(tx.get("remaining_amount", tx.get("amount", 0)))
        interest = calculate_interest_for_transaction(tx, calculation_date)
        
        if tx_type == "lent":
            total_receivable_principal += remaining
            total_receivable_interest += interest
        elif tx_type == "borrowed":
            total_payable_principal += remaining
            total_payable_interest += interest
            
    running_balance = total_receivable_principal - total_payable_principal
    total_interest = total_receivable_interest - total_payable_interest
    
    return {
        "receivable_principal": round(total_receivable_principal, 2),
        "payable_principal": round(total_payable_principal, 2),
        "receivable_interest": round(total_receivable_interest, 2),
        "payable_interest": round(total_payable_interest, 2),
        "running_balance": round(running_balance, 2),
        "net_interest": round(total_interest, 2),
        "total_receivable": round(total_receivable_principal + total_receivable_interest, 2),
        "total_payable": round(total_payable_principal + total_payable_interest, 2)
    }

def calculate_party_summary(loans, payments_by_loan=None, calculation_date=None):
    """
    Calculates running balance, receivable/payable principal/interest, etc. over split loan entities.
    Falls back to legacy transactions list parsing if payments_by_loan is not a dictionary.
    """
    if not isinstance(payments_by_loan, dict):
        # Fallback to legacy transactions list calculation
        # If payments_by_loan was passed as a calculation date instead, adjust parameters
        c_date = payments_by_loan if isinstance(payments_by_loan, (datetime, str)) else calculation_date
        return calculate_party_summary_legacy(loans, c_date)

    if not calculation_date:
        calculation_date = datetime.utcnow()
        
    total_receivable_principal = 0.0
    total_payable_principal = 0.0
    total_receivable_interest = 0.0
    total_payable_interest = 0.0
    
    for loan in loans:
        loan_id = loan.get("id") or loan.get("loan_id")
        loan_type = loan.get("type", "lent")
        remaining = float(loan.get("remaining_principal", loan.get("principal", 0)))
        
        # Fetch repayments for this loan
        loan_payments = payments_by_loan.get(loan_id, [])
        interest = calculate_interest_for_loan(loan, loan_payments, calculation_date)
        
        if loan_type == "lent":
            total_receivable_principal += remaining
            total_receivable_interest += interest
        elif loan_type == "borrowed":
            total_payable_principal += remaining
            total_payable_interest += interest
            
    running_balance = total_receivable_principal - total_payable_principal
    total_interest = total_receivable_interest - total_payable_interest
    
    return {
        "receivable_principal": round(total_receivable_principal, 2),
        "payable_principal": round(total_payable_principal, 2),
        "receivable_interest": round(total_receivable_interest, 2),
        "payable_interest": round(total_payable_interest, 2),
        "running_balance": round(running_balance, 2),
        "net_interest": round(total_interest, 2),
        "total_receivable": round(total_receivable_principal + total_receivable_interest, 2),
        "total_payable": round(total_payable_principal + total_payable_interest, 2)
    }

def generate_yearly_ledger_report_legacy(transactions, calculation_date=None):
    """Legacy helper to compile yearly reports from transactions."""
    if not calculation_date:
        calculation_date = datetime.utcnow()
        
    yearly_data = {}
    
    for tx in transactions:
        tx_date = tx.get("date")
        if isinstance(tx_date, str):
            try:
                tx_date = datetime.fromisoformat(tx_date.replace("Z", "+00:00"))
            except ValueError:
                tx_date = datetime.strptime(tx_date[:10], "%Y-%m-%d")
        
        if tx_date and tx_date.tzinfo:
            tx_date = tx_date.replace(tzinfo=None)
            
        year = tx_date.year
        if year not in yearly_data:
            yearly_data[year] = {
                "year": year,
                "lent_principal": 0.0,
                "borrowed_principal": 0.0,
                "interest_accrued_lent": 0.0,
                "interest_accrued_borrowed": 0.0,
                "loans_count": 0,
                "loans": []
            }
            
        tx_type = tx.get("type", "lent")
        amount = float(tx.get("amount", 0))
        interest = calculate_interest_for_transaction(tx, calculation_date)
        
        tx_copy = tx.copy()
        if isinstance(tx_copy.get("date"), datetime):
            tx_copy["date"] = tx_copy["date"].isoformat()
        if isinstance(tx_copy.get("created_at"), datetime):
            tx_copy["created_at"] = tx_copy["created_at"].isoformat()
            
        yearly_data[year]["loans_count"] += 1
        yearly_data[year]["loans"].append({
            **tx_copy,
            "interest_accrued": interest
        })
        
        if tx_type == "lent":
            yearly_data[year]["lent_principal"] += amount
            yearly_data[year]["interest_accrued_lent"] += interest
        elif tx_type == "borrowed":
            yearly_data[year]["borrowed_principal"] += amount
            yearly_data[year]["interest_accrued_borrowed"] += interest
            
    for year, data in yearly_data.items():
        data["lent_principal"] = round(data["lent_principal"], 2)
        data["borrowed_principal"] = round(data["borrowed_principal"], 2)
        data["interest_accrued_lent"] = round(data["interest_accrued_lent"], 2)
        data["interest_accrued_borrowed"] = round(data["interest_accrued_borrowed"], 2)
        
    return yearly_data

def generate_yearly_ledger_report(loans, payments_by_loan=None, calculation_date=None):
    """
    Groups loan history and interest aggregates by calendar year of the loan start date.
    Falls back to legacy transactions list parsing if payments_by_loan is not a dictionary.
    """
    if not isinstance(payments_by_loan, dict):
        c_date = payments_by_loan if isinstance(payments_by_loan, (datetime, str)) else calculation_date
        return generate_yearly_ledger_report_legacy(loans, c_date)

    if not calculation_date:
        calculation_date = datetime.utcnow()
        
    yearly_data = {}
    
    for loan in loans:
        start_date = loan.get("start_date") or loan.get("date")
        if isinstance(start_date, str):
            try:
                start_date = datetime.fromisoformat(start_date.replace("Z", "+00:00"))
            except ValueError:
                start_date = datetime.strptime(start_date[:10], "%Y-%m-%d")
        
        # naive format
        if start_date and start_date.tzinfo:
            start_date = start_date.replace(tzinfo=None)
            
        year = start_date.year
        if year not in yearly_data:
            yearly_data[year] = {
                "year": year,
                "lent_principal": 0.0,
                "borrowed_principal": 0.0,
                "interest_accrued_lent": 0.0,
                "interest_accrued_borrowed": 0.0,
                "loans_count": 0,
                "loans": []
            }
            
        loan_type = loan.get("type", "lent")
        principal = float(loan.get("principal", 0))
        loan_id = loan.get("id") or loan.get("loan_id")
        
        loan_payments = payments_by_loan.get(loan_id, [])
        interest = calculate_interest_for_loan(loan, loan_payments, calculation_date)
        
        # Serialize dates for JSON output compatibility
        loan_copy = loan.copy()
        if isinstance(loan_copy.get("start_date"), datetime):
            loan_copy["start_date"] = loan_copy["start_date"].isoformat()
        if isinstance(loan_copy.get("date"), datetime):
            loan_copy["date"] = loan_copy["date"].isoformat()
        if isinstance(loan_copy.get("due_date"), datetime):
            loan_copy["due_date"] = loan_copy["due_date"].isoformat()
        if isinstance(loan_copy.get("created_at"), datetime):
            loan_copy["created_at"] = loan_copy["created_at"].isoformat()
            
        yearly_data[year]["loans_count"] += 1
        yearly_data[year]["loans"].append({
            **loan_copy,
            "interest_accrued": interest
        })
        
        if loan_type == "lent":
            yearly_data[year]["lent_principal"] += principal
            yearly_data[year]["interest_accrued_lent"] += interest
        elif loan_type == "borrowed":
            yearly_data[year]["borrowed_principal"] += principal
            yearly_data[year]["interest_accrued_borrowed"] += interest
            
    # Round all values in yearly summaries
    for year, data in yearly_data.items():
        data["lent_principal"] = round(data["lent_principal"], 2)
        data["borrowed_principal"] = round(data["borrowed_principal"], 2)
        data["interest_accrued_lent"] = round(data["interest_accrued_lent"], 2)
        data["interest_accrued_borrowed"] = round(data["interest_accrued_borrowed"], 2)
        
    return yearly_data
