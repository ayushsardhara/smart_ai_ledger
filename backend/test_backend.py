import unittest
from datetime import datetime, timedelta
from services.interest_service import (
    calculate_days_between,
    calculate_interest_for_transaction,
    calculate_party_summary,
    generate_yearly_ledger_report
)
from services.llm_service import parse_locally_fallback

class TestInterestEngine(unittest.TestCase):
    
    def test_days_between(self):
        d1 = datetime(2026, 1, 1)
        d2 = datetime(2026, 1, 11)
        self.assertEqual(calculate_days_between(d1, d2), 10)
        
        # Test string format parsing tolerance indirectly
        self.assertEqual(calculate_days_between(d1.date(), d2.date()), 10)

    def test_interest_monthly_simple(self):
        # 1 lakh (100,000) lent at 2% per month for exactly 30 days
        tx = {
            "amount": 100000.0,
            "remaining_amount": 100000.0,
            "type": "lent",
            "interest_rate": 2.0,
            "interest_type": "monthly_simple",
            "date": (datetime.now() - timedelta(days=30)).isoformat(),
            "status": "active"
        }
        interest = calculate_interest_for_transaction(tx)
        self.assertEqual(interest, 2000.0) # 100000 * 0.02 * (30/30) = 2000

    def test_interest_annual_simple(self):
        # 1 lakh lent at 12% per year for exactly 365 days
        tx = {
            "amount": 100000.0,
            "remaining_amount": 100000.0,
            "type": "lent",
            "interest_rate": 12.0,
            "interest_type": "annual_simple",
            "date": (datetime.now() - timedelta(days=365)).isoformat(),
            "status": "active"
        }
        interest = calculate_interest_for_transaction(tx)
        self.assertEqual(interest, 12000.0) # 100000 * 0.12 * (365/365) = 12000

    def test_interest_flat(self):
        # 50,000 lent at 5% flat fee
        tx = {
            "amount": 50000.0,
            "remaining_amount": 50000.0,
            "type": "lent",
            "interest_rate": 5.0,
            "interest_type": "flat",
            "date": (datetime.now() - timedelta(days=100)).isoformat(),
            "status": "active"
        }
        interest = calculate_interest_for_transaction(tx)
        self.assertEqual(interest, 2500.0) # 50000 * 0.05 = 2500

    def test_calculate_party_summary(self):
        now = datetime.now()
        txs = [
            {
                "amount": 10000.0,
                "remaining_amount": 10000.0,
                "type": "lent",
                "interest_rate": 0.0,
                "interest_type": "flat",
                "date": now.isoformat(),
                "status": "active"
            },
            {
                "amount": 5000.0,
                "remaining_amount": 5000.0,
                "type": "borrowed",
                "interest_rate": 0.0,
                "interest_type": "flat",
                "date": now.isoformat(),
                "status": "active"
            }
        ]
        summary = calculate_party_summary(txs)
        self.assertEqual(summary['receivable_principal'], 10000.0)
        self.assertEqual(summary['payable_principal'], 5000.0)
        self.assertEqual(summary['running_balance'], 5000.0) # 10000 - 5000 = 5000

    def test_generate_yearly_ledger_report(self):
        txs = [
            {
                "amount": 10000.0,
                "type": "lent",
                "date": "2023-05-15",
                "status": "paid" # Paid/unpaid doesn't change principal total in yearly overview
            },
            {
                "amount": 25000.0,
                "type": "borrowed",
                "date": "2024-08-20",
                "status": "active"
            }
        ]
        report = generate_yearly_ledger_report(txs)
        self.assertIn(2023, report)
        self.assertIn(2024, report)
        self.assertEqual(report[2023]["lent_principal"], 10000.0)
        self.assertEqual(report[2024]["borrowed_principal"], 25000.0)


class TestLLMParser(unittest.TestCase):

    def test_parse_locally_fallback_lent(self):
        msg = "Ramesh ko 2 lakh diye 3 taka vyaj par"
        res = parse_locally_fallback(msg, "2026-05-23 12:00:00")
        
        self.assertEqual(res["intent"], "add_transaction")
        self.assertTrue(res["is_complete"])
        self.assertEqual(res["transaction"]["person"], "Ramesh")
        self.assertEqual(res["transaction"]["amount"], 200000.0)
        self.assertEqual(res["transaction"]["type"], "lent")
        self.assertEqual(res["transaction"]["interest_rate"], 3.0)

    def test_parse_locally_fallback_borrowed(self):
        msg = "Mahesh se 50000 liye 1 percent interest par"
        res = parse_locally_fallback(msg, "2026-05-23 12:00:00")
        
        self.assertEqual(res["intent"], "add_transaction")
        self.assertTrue(res["is_complete"])
        self.assertEqual(res["transaction"]["person"], "Mahesh")
        self.assertEqual(res["transaction"]["amount"], 50000.0)
        self.assertEqual(res["transaction"]["type"], "borrowed")
        self.assertEqual(res["transaction"]["interest_rate"], 1.0)


if __name__ == '__main__':
    unittest.main()
