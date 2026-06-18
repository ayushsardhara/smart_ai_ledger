import logging
from datetime import datetime
from flask import Blueprint, request, jsonify
from config import db
from services.firebase_service import add_repayment, add_loan
from services.interest_service import calculate_party_summary, generate_yearly_ledger_report

logger = logging.getLogger(__name__)
ledger_bp = Blueprint('ledger', __name__)

def fetch_all_user_loans(user_id):
    """Utility to query all loans for a user from Firestore."""
    if db is None:
        return []
    try:
        loans_ref = db.collection('users').document(user_id).collection('loans').order_by('start_date')
        loans = []
        for doc in loans_ref.stream():
            data = doc.to_dict()
            data['id'] = doc.id
            loans.append(data)
        return loans
    except Exception as e:
        logger.error(f"Error fetching user loans from Firestore: {e}")
        return []

def fetch_all_user_payments(user_id):
    """Utility to query all payments for a user from Firestore."""
    if db is None:
        return []
    try:
        payments_ref = db.collection('users').document(user_id).collection('payments')
        payments = []
        for doc in payments_ref.stream():
            data = doc.to_dict()
            data['id'] = doc.id
            payments.append(data)
        return payments
    except Exception as e:
        logger.error(f"Error fetching user payments from Firestore: {e}")
        return []

@ledger_bp.route('/api/ledger/summary', methods=['GET'])
def get_ledger_summary():
    """
    Exposes global financial aggregates (receivable, payable, monthly interest, net balance).
    """
    user_id = request.args.get('user_id')
    if not user_id:
        return jsonify({"error": "Missing user_id parameter"}), 400
        
    try:
        loans = fetch_all_user_loans(user_id)
        payments = fetch_all_user_payments(user_id)
        
        # Group payments by loan_id
        payments_by_loan = {}
        for pm in payments:
            l_id = pm.get('loan_id')
            if l_id not in payments_by_loan:
                payments_by_loan[l_id] = []
            payments_by_loan[l_id].append(pm)
            
        summary = calculate_party_summary(loans, payments_by_loan)
        return jsonify(summary), 200
    except Exception as e:
        logger.error(f"Error serving ledger summary: {e}", exc_info=True)
        return jsonify({"error": str(e)}), 500

@ledger_bp.route('/api/ledger/yearly-report', methods=['GET'])
def get_yearly_report():
    """
    Exposes ledger data organized chronologically by calendar year,
    detailing lent/borrowed principals and interest earnings per year.
    """
    user_id = request.args.get('user_id')
    if not user_id:
        return jsonify({"error": "Missing user_id parameter"}), 400
        
    try:
        loans = fetch_all_user_loans(user_id)
        payments = fetch_all_user_payments(user_id)
        
        payments_by_loan = {}
        for pm in payments:
            l_id = pm.get('loan_id')
            if l_id not in payments_by_loan:
                payments_by_loan[l_id] = []
            payments_by_loan[l_id].append(pm)

        report = generate_yearly_ledger_report(loans, payments_by_loan)
        
        # Serialize report for JSON output compatibility
        serialized_report = {}
        for year, data in report.items():
            serialized_report[str(year)] = {
                "year": data['year'],
                "lent_principal": data['lent_principal'],
                "borrowed_principal": data['borrowed_principal'],
                "interest_accrued_lent": data['interest_accrued_lent'],
                "interest_accrued_borrowed": data['interest_accrued_borrowed'],
                "loans_count": data['loans_count'],
                "loans": data['loans']
            }
            
        return jsonify(serialized_report), 200
    except Exception as e:
        logger.error(f"Error serving yearly ledger report: {e}", exc_info=True)
        return jsonify({"error": str(e)}), 500

@ledger_bp.route('/api/ledger/repayment', methods=['POST'])
def post_repayment():
    """
    Creates a new manual repayment transaction allocating cash back to a specific loan.
    """
    data = request.get_json() or {}
    user_id = data.get('user_id')
    loan_id = data.get('loan_id')
    party_id = data.get('party_id')
    amount = data.get('amount')
    notes = data.get('notes', 'Manual Repayment')
    payment_date = data.get('payment_date')
    
    if not user_id or not loan_id or not party_id or amount is None:
        return jsonify({"error": "Missing required fields (user_id, loan_id, party_id, amount)"}), 400
        
    try:
        payment_payload = {
            'loan_id': loan_id,
            'party_id': party_id,
            'amount': float(amount),
            'notes': notes,
            'payment_date': payment_date
        }
        payment_id = add_repayment(user_id, payment_payload)
        return jsonify({
            "status": "success",
            "message": f"Repayment of INR {amount:.2f} logged successfully",
            "payment_id": payment_id
        }), 200
    except Exception as e:
        logger.error(f"Error posting repayment: {e}", exc_info=True)
        return jsonify({"error": str(e)}), 500

@ledger_bp.route('/api/ledger/loan', methods=['POST'])
def post_loan():
    """
    Manually creates a new loan.
    """
    data = request.get_json() or {}
    user_id = data.get('user_id')
    person = data.get('person') # party name
    amount = data.get('amount')
    interest_rate = data.get('interest_rate', 0.0)
    interest_type = data.get('interest_type', 'monthly_simple')
    loan_type = data.get('type', 'lent')
    notes = data.get('notes', '')
    date = data.get('date')
    due_date = data.get('due_date')
    
    if not user_id or not person or amount is None:
        return jsonify({"error": "Missing required fields (user_id, person, amount)"}), 400
        
    try:
        loan_payload = {
            'person': person,
            'amount': float(amount),
            'interest_rate': float(interest_rate),
            'interest_type': interest_type,
            'type': loan_type,
            'notes': notes,
            'date': date,
            'due_date': due_date
        }
        loan_id = add_loan(user_id, loan_payload)
        return jsonify({
            "status": "success",
            "message": f"Loan of INR {amount:.2f} created successfully for {person}",
            "loan_id": loan_id
        }), 200
    except Exception as e:
        logger.error(f"Error posting loan: {e}", exc_info=True)
        return jsonify({"error": str(e)}), 500
