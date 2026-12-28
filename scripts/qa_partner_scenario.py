#!/usr/bin/env python3
"""Offline sensitivity analysis. Requires explicit inputs. No customer or order identifiers."""
import argparse
import json
from decimal import Decimal, ROUND_DOWN, InvalidOperation

def scenario(clicks, completion_percent, cancelled_percent, settled_average_krw, commission_percent):
    if type(clicks) is not int or type(settled_average_krw) is not int or min(clicks, settled_average_krw) < 0:
        raise ValueError("Clicks and KRW must be nonnegative integers")
    try:
        rates = [Decimal(str(p)) for p in (completion_percent, cancelled_percent, commission_percent)]
    except InvalidOperation as error:
        raise ValueError("Invalid percentage") from error
    if not all(p.is_finite() and Decimal(0) <= p <= Decimal(100) for p in rates):
        raise ValueError("Each percentage must be between 0 and 100")
    conversion, cancellations, commission = rates
    fulfilled = Decimal(clicks) * conversion * (100 - cancellations) / 10_000
    payout = fulfilled * settled_average_krw * commission / 100
    return {"scenario_only": True, "expected_settled_orders": str(fulfilled),
            "estimated_gross_krw": int(payout.to_integral_value(rounding=ROUND_DOWN))}

if __name__ == "__main__":
    cmd = argparse.ArgumentParser(description=__doc__)
    cmd.add_argument("--clicks", type=int, required=True)
    cmd.add_argument("--completion-percent", required=True)
    cmd.add_argument("--cancelled-percent", required=True)
    cmd.add_argument("--settled-average-krw", type=int, required=True)
    cmd.add_argument("--commission-percent", required=True)
    print(json.dumps(scenario(**vars(cmd.parse_args()))))
