import logging
from datetime import datetime
from config import db, init_firebase
from firebase_admin import firestore
from services.interest_service import calculate_interest_for_loan, calculate_party_summary

logger = logging.getLogger(__name__)

# Ensure Firebase is initialized
db = init_firebase()

def save_chat_message(user_id, sender, message):
    """Saves a message in the user's chat history collection."""
    if db is None:
        logger.warning("Firestore client is not initialized. Skipping save_chat_message.")
        return None
        
    try:
        chat_ref = db.collection('users').document(user_id).collection('chat_history').document()
        msg_data = {
            'sender': sender, # "user" | "ai"
            'message': message,
            'timestamp': datetime.utcnow()
        }
        chat_ref.set(msg_data)
        return chat_ref.id
    except Exception as e:
        logger.error(f"Error saving chat message to Firestore: {e}")
        return None

def get_chat_history(user_id, limit=10):
    """Retrieves recent chat messages for context."""
    if db is None:
        return []
        
    try:
        history_ref = (db.collection('users')
                       .document(user_id)
                       .collection('chat_history')
                       .order_by('timestamp', direction='DESCENDING')
                       .limit(limit))
        docs = history_ref.stream()
        messages = []
        for doc in docs:
            data = doc.to_dict()
            messages.append({
                'sender': data.get('sender'),
                'message': data.get('message'),
                'timestamp': data.get('timestamp').isoformat() if data.get('timestamp') else None
            })
        # Reverse to get chronological order
        messages.reverse()
        return messages
    except Exception as e:
        logger.error(f"Error fetching chat history from Firestore: {e}")
        return []

def get_or_create_party_by_name(user_id, party_name, party_phone=None):
    """
    Looks up a party by name (case-insensitive) or creates a new one.
    """
    if db is None:
        return {"id": "mock_party_id", "name": party_name, "current_net_balance": 0.0, "current_balance": 0.0}
        
    try:
        parties_ref = db.collection('users').document(user_id).collection('parties')
        # Exact match query
        query = parties_ref.where('name', '==', party_name).limit(1).stream()
        
        for doc in query:
            party_data = doc.to_dict()
            party_data['id'] = doc.id
            return party_data
            
        # Case insensitive/substring lookup (fallback scan of all names)
        all_docs = parties_ref.stream()
        for doc in all_docs:
            p_data = doc.to_dict()
            if p_data.get('name', '').strip().lower() == party_name.strip().lower():
                p_data['id'] = doc.id
                return p_data

        # If still not found, create a new party
        logger.info(f"Creating new party with name '{party_name}' for user '{user_id}'")
        new_party_ref = parties_ref.document()
        new_party_data = {
            'name': party_name,
            'phone': party_phone or '',
            'address': '',
            'notes': '',
            'current_net_balance': 0.0,
            'current_balance': 0.0,
            'total_interest_earned': 0.0,
            'last_transaction_at': datetime.utcnow(),
            'created_at': datetime.utcnow()
        }
        new_party_ref.set(new_party_data)
        new_party_data['id'] = new_party_ref.id
        return new_party_data
    except Exception as e:
        logger.error(f"Error in get_or_create_party: {e}")
        raise e

def create_ledger_entry(user_id, party_id, loan_id, entry_type, amount, description, timestamp=None):
    """Writes an auditable entry to the ledger_entries collection."""
    if db is None:
        return "mock_ledger_entry_id"
    
    try:
        entry_ref = db.collection('users').document(user_id).collection('ledger_entries').document()
        entry_data = {
            'party_id': party_id,
            'loan_id': loan_id,
            'type': entry_type, # "loan_created" | "repayment" | "interest_collected" | "loan_closed" | "adjustment"
            'amount': float(amount),
            'description': description,
            'created_at': timestamp or datetime.utcnow()
        }
        entry_ref.set(entry_data)
        return entry_ref.id
    except Exception as e:
        logger.error(f"Error creating ledger entry: {e}")
        return None

def add_loan(user_id, loan_data):
    """
    Creates a new loan document.
    Updates the party's net running balance and creates a ledger entry.
    """
    if db is None:
        return "mock_loan_id"

    try:
        party_name = loan_data.get('person')
        principal = float(loan_data.get('amount', loan_data.get('principal', 0)))
        loan_type = loan_data.get('type', 'lent') # "lent" | "borrowed"
        
        # 1. Get or create party
        party = get_or_create_party_by_name(user_id, party_name)
        party_id = party['id']
        
        # 2. Parse dates
        start_datetime = datetime.utcnow()
        if loan_data.get('date'):
            try:
                start_datetime = datetime.fromisoformat(loan_data['date'].replace("Z", "+00:00"))
            except ValueError:
                start_datetime = datetime.strptime(loan_data['date'][:10], "%Y-%m-%d")
                
        due_datetime = None
        if loan_data.get('due_date'):
            try:
                due_datetime = datetime.fromisoformat(loan_data['due_date'].replace("Z", "+00:00"))
            except ValueError:
                due_datetime = datetime.strptime(loan_data['due_date'][:10], "%Y-%m-%d")
                
        # Strip timezone info
        if start_datetime.tzinfo:
            start_datetime = start_datetime.replace(tzinfo=None)
        if due_datetime and due_datetime.tzinfo:
            due_datetime = due_datetime.replace(tzinfo=None)

        # 3. Create Loan
        loan_ref = db.collection('users').document(user_id).collection('loans').document()
        new_loan = {
            'party_id': party_id,
            'type': loan_type,
            'principal': principal,
            'remaining_principal': principal,
            'interest_rate': float(loan_data.get('interest_rate', 0.0)),
            'interest_type': loan_data.get('interest_type', 'monthly_simple'),
            'start_date': start_datetime,
            'due_date': due_datetime,
            'status': 'active',
            'notes': loan_data.get('notes', ''),
            'created_at': datetime.utcnow()
        }
        loan_ref.set(new_loan)
        
        # 4. Write audit ledger entry
        desc = f"New loan of INR {principal:.2f} created. Interest: {new_loan['interest_rate']}% ({new_loan['interest_type']})."
        create_ledger_entry(user_id, party_id, loan_ref.id, "loan_created", principal, desc, start_datetime)
        
        # 5. Update Party balance in a Firestore transaction
        party_ref = db.collection('users').document(user_id).collection('parties').document(party_id)
        balance_delta = principal if loan_type == 'lent' else -principal

        @firestore.transactional
        def update_party_tx(transaction, p_ref):
            snapshot = p_ref.get(transaction=transaction)
            cur_bal = snapshot.get('current_net_balance') or snapshot.get('current_balance') or 0.0
            new_bal = cur_bal + balance_delta
            transaction.update(p_ref, {
                'current_net_balance': round(new_bal, 2),
                'current_balance': round(new_bal, 2), # compatibility
                'last_transaction_at': start_datetime
            })
            
        transaction = db.transaction()
        update_party_tx(transaction, party_ref)
        
        return loan_ref.id
    except Exception as e:
        logger.error(f"Error creating loan: {e}", exc_info=True)
        raise e

def add_repayment(user_id, payment_data):
    """
    Creates a repayment payment document.
    Reduces the remaining principal of the specified loan, closes the loan if settled,
    updates party running balance, and writes a ledger entry.
    """
    if db is None:
        return "mock_payment_id"

    try:
        loan_id = payment_data.get('loan_id')
        party_id = payment_data.get('party_id')
        amount = float(payment_data.get('amount'))
        notes = payment_data.get('notes', '')
        
        pay_datetime = datetime.utcnow()
        if payment_data.get('payment_date') or payment_data.get('date'):
            date_str = payment_data.get('payment_date') or payment_data.get('date')
            try:
                pay_datetime = datetime.fromisoformat(date_str.replace("Z", "+00:00"))
            except ValueError:
                pay_datetime = datetime.strptime(date_str[:10], "%Y-%m-%d")

        if pay_datetime.tzinfo:
            pay_datetime = pay_datetime.replace(tzinfo=None)

        # 1. Fetch the Loan
        loan_ref = db.collection('users').document(user_id).collection('loans').document(loan_id)
        loan_doc = loan_ref.get()
        if not loan_doc.exists:
            raise ValueError(f"Loan with ID {loan_id} does not exist.")
            
        loan = loan_doc.to_dict()
        loan_type = loan.get('type', 'lent')
        rem_principal = float(loan.get('remaining_principal', loan.get('principal', 0)))
        
        # 2. Subtract repayment from remaining principal
        new_rem_principal = rem_principal - amount
        if new_rem_principal <= 0.01: # Handle precision
            new_rem_principal = 0.0
            status = 'closed'
        else:
            status = 'active'
            
        # 3. Create Payment document
        payment_ref = db.collection('users').document(user_id).collection('payments').document()
        payment_ref.set({
            'loan_id': loan_id,
            'party_id': party_id,
            'amount': amount,
            'payment_date': pay_datetime,
            'payment_type': 'repayment',
            'notes': notes,
            'created_at': datetime.utcnow()
        })
        
        # 4. Update Loan Status and remaining principal
        loan_ref.update({
            'remaining_principal': new_rem_principal,
            'status': status
        })
        
        # 5. Create Ledger Entry
        desc = f"Repayment of INR {amount:.2f} received/paid. Remaining Principal: INR {new_rem_principal:.2f}."
        create_ledger_entry(user_id, party_id, loan_id, "repayment", amount, desc, pay_datetime)
        
        if status == 'closed':
            close_desc = f"Loan {loan_id} fully settled and closed."
            create_ledger_entry(user_id, party_id, loan_id, "loan_closed", 0.0, close_desc, pay_datetime)
            
        # 6. Update Party Net Balance
        # If it's a "lent" loan (receivable), a repayment reduces the receivable balance (negative delta to receivable).
        # If it's a "borrowed" loan (payable), a repayment reduces the payable balance (positive delta back to net balance towards 0).
        party_ref = db.collection('users').document(user_id).collection('parties').document(party_id)
        balance_delta = -amount if loan_type == 'lent' else amount
        
        @firestore.transactional
        def update_party_repayment_tx(transaction, p_ref):
            snapshot = p_ref.get(transaction=transaction)
            cur_bal = snapshot.get('current_net_balance') or snapshot.get('current_balance') or 0.0
            new_bal = cur_bal + balance_delta
            transaction.update(p_ref, {
                'current_net_balance': round(new_bal, 2),
                'current_balance': round(new_bal, 2),
                'last_transaction_at': pay_datetime
            })
            
        transaction = db.transaction()
        update_party_repayment_tx(transaction, party_ref)
        
        return payment_ref.id
    except Exception as e:
        logger.error(f"Error recording repayment: {e}", exc_info=True)
        raise e

def add_transaction(user_id, tx_data):
    """
    Main compatibility router for processing transactions parsed from the LLM chat.
    If the transaction type is a standard 'lent' or 'borrowed' action:
       - Creates a Loan.
    If the transaction type indicates a repayment or return (or is marked as repayment):
       - Finds an active loan and logs a repayment.
    """
    tx_type = tx_data.get('type', 'lent')
    
    # Check if this is a payment return/settlement
    is_repayment = tx_type in ['repayment', 'payment', 'return', 'returned', 'paid_back'] or (
        tx_type == 'borrowed' and float(tx_data.get('interest_rate', 0.0)) == 0.0 and any(
            w in tx_data.get('notes', '').lower() for w in ['pay', 'return', 'clear', 'jama', 'vapas', 'repayment']
        )
    )
    
    if is_repayment:
        party_name = tx_data.get('person')
        amount = float(tx_data.get('amount', 0))
        party = get_or_create_party_by_name(user_id, party_name)
        party_id = party['id']
        
        # Look for the oldest active loan for this party
        loans_ref = db.collection('users').document(user_id).collection('loans')
        active_loans = loans_ref.where('party_id', '==', party_id).where('status', '==', 'active').stream()
        
        loans_list = []
        for doc in active_loans:
            ld = doc.to_dict()
            ld['id'] = doc.id
            loans_list.append(ld)
            
        if not loans_list:
            # If no active loan, we record it as a borrowed loan (payable) instead of failing
            logger.warning(f"No active loan found for party {party_name} to allocate repayment of {amount}. Creating as borrowed loan.")
            tx_data['type'] = 'borrowed'
            return add_loan(user_id, tx_data)
            
        # Allocate to the oldest active loan
        loans_list.sort(key=lambda x: x.get('start_date') or x.get('created_at'))
        target_loan = loans_list[0]
        
        payment_payload = {
            'loan_id': target_loan['id'],
            'party_id': party_id,
            'amount': amount,
            'date': tx_data.get('date'),
            'notes': tx_data.get('notes', 'Allocated automatically from chat')
        }
        return add_repayment(user_id, payment_payload)
    else:
        # Standard loan (lent/borrowed)
        return add_loan(user_id, tx_data)

def get_user_ledger_context(user_id):
    """
    Fetches all parties, loans, payments, and ledger entries, calculates
    running totals using the interest engine, and builds a rich text prompt context.
    """
    if db is None:
        return "No data. Running in mock mode."
        
    try:
        # 1. Fetch Parties
        parties_ref = db.collection('users').document(user_id).collection('parties')
        parties = [doc.to_dict() for doc in parties_ref.stream()]
        
        # 2. Fetch Loans (excluding reversed loans)
        loans_ref = db.collection('users').document(user_id).collection('loans')
        loans = []
        for doc in loans_ref.stream():
            ld = doc.to_dict()
            ld['id'] = doc.id
            if ld.get('status') == 'reversed' or ld.get('is_reversed') is True:
                continue
            loans.append(ld)
            
        # 3. Fetch Payments and Reversals for chronological accounting
        revs_ref = db.collection('users').document(user_id).collection('reversals')
        reversals = []
        try:
            for rdoc in revs_ref.stream():
                rdata = rdoc.to_dict()
                rdata['id'] = rdoc.id
                reversals.append(rdata)
        except Exception:
            pass

        reversals_by_loan = {}
        for rev in reversals:
            l_id = rev.get('loan_id')
            if l_id:
                reversals_by_loan.setdefault(l_id, []).append(rev)

        payments_ref = db.collection('users').document(user_id).collection('payments')
        payments = []
        for doc in payments_ref.stream():
            pm = doc.to_dict()
            pm['id'] = doc.id
            payments.append(pm)
            
        # Group payments by loan ID
        payments_by_loan = {}
        for pm in payments:
            l_id = pm.get('loan_id')
            if l_id not in payments_by_loan:
                payments_by_loan[l_id] = []
            payments_by_loan[l_id].append(pm)

        # 4. Calculate interest summaries and aggregates chronologically
        summary = calculate_party_summary(loans, payments_by_loan, reversals_by_loan=reversals_by_loan)
        
        # Group loans by party for details
        loans_by_party = {}
        for l in loans:
            p_id = l.get('party_id')
            if p_id not in loans_by_party:
                loans_by_party[p_id] = []
            loans_by_party[p_id].append(l)

        # Format a textual summary
        context_str = f"Ledger Context Summary:\n"
        context_str += f"- Total Receivable (including interest accrued): INR {summary['total_receivable']}\n"
        context_str += f"- Total Payable (including interest accrued): INR {summary['total_payable']}\n"
        context_str += f"- Running Net Balance: INR {summary['running_balance']} (Positive means we receive, Negative means we pay)\n\n"
        
        context_str += "Parties & Loans List:\n"
        for p in parties:
            p_id = p.get('id')
            p_name = p.get('name')
            p_balance = p.get('current_net_balance') or p.get('current_balance') or 0.0
            context_str += f"- Name: {p_name}, Phone: {p.get('phone') or 'N/A'}, Net Balance: INR {p_balance}\n"
            
            p_loans = loans_by_party.get(p_id, [])
            active_p_loans = [l for l in p_loans if l.get('status') == 'active']
            if active_p_loans:
                context_str += "  Active Loans:\n"
                for l in active_p_loans:
                    l_id = l.get('id')
                    l_payments = payments_by_loan.get(l_id, [])
                    l_reversals = reversals_by_loan.get(l_id, [])
                    interest = calculate_interest_for_loan(l, l_payments, reversals=l_reversals)
                    l_rem = l.get('remaining_principal', l.get('principal', 0))
                    l_start = l.get('start_date')
                    l_start_str = l_start.strftime('%Y-%m-%d') if hasattr(l_start, 'strftime') else str(l_start)[:10]
                    context_str += f"    * Loan ID: {l_id}, Principal: {l.get('principal')}, Remaining Principal: {l_rem}, Rate: {l.get('interest_rate')}% ({l.get('interest_type')}), Accrued Interest: {interest}, Start Date: {l_start_str}\n"
            else:
                context_str += "  No active loans.\n"
                
        # 5. Fetch Recent Ledger Entries
        entries_ref = db.collection('users').document(user_id).collection('ledger_entries').order_by('created_at', direction='DESCENDING').limit(20)
        entries = []
        for doc in entries_ref.stream():
            ent = doc.to_dict()
            if ent.get('created_at'):
                ent['created_at'] = ent['created_at'].strftime('%Y-%m-%d') if hasattr(ent['created_at'], 'strftime') else str(ent['created_at'])[:10]
            entries.append(ent)
            
        context_str += "\nRecent Ledger Activity Timeline:\n"
        for ent in entries:
            context_str += f"- [{ent.get('created_at')}] Type: {ent.get('type')}, Amount: INR {ent.get('amount')}, Desc: {ent.get('description')}\n"
            
        return context_str
    except Exception as e:
        logger.error(f"Error creating user ledger context: {e}", exc_info=True)
        return f"Error retrieving context: {e}"
