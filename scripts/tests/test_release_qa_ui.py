"""No network. Validate identity and fail-closed rules for the UI acceptance runner."""
from pathlib import Path
import sys
from unittest import TestCase
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import release_qa_ui as ui


class JourneyChecks(TestCase):
    def setUp(self):
        self.client = Mock()
        self.keys = {'target': ('target', 'red', 'XXL')}
        self.row = dict(id='saved', client_item_id='cid', source_code='uniqlo', source_product_key='E492561',
                        product_id='target', product_variant_id='red', product_size_id='XXL')

    def test_requires_opt_in_before_network_or_device_access(self):
        with patch.dict(ui.os.environ, {}, clear=True), self.assertRaises(ui.db.Blocked):
            ui.run({}, Path('.'))

    def test_mismatched_identity_and_duplicate_refuse_cleanup(self):
        for rows in [[dict(self.row, product_variant_id='grey')], [dict(self.row, product_size_id='L')],
                     [dict(self.row, source_code='other')], [self.row, self.row]]:
            with self.subTest(rows=rows), self.assertRaises(ui.db.Failed):
                self.client.rpc.side_effect = [rows, [self.row]]
                ui.exact_items(self.client, self.keys)
                self.assertFalse(any('delete' in call.args[1] for call in self.client.rpc.call_args_list))

    def test_history_must_match_chosen_closet_and_target(self):
        items = {'first': dict(client_item_id='selected')}
        history = dict(target_product_id='target', target_variant_id='red', reference_client_item_id='selected')
        self.client.rpc.return_value = [history]
        self.assertEqual(ui.direct_history(self.client, items, self.keys), [history])
        for field in history:
            with self.subTest(field=field), self.assertRaises(ui.db.Failed):
                self.client.rpc.return_value = [{**history, field: 'unrelated'}]
                ui.direct_history(self.client, items, self.keys)

    def test_real_comparison_requires_two_distinct_completed_histories_and_raw_snapshot(self):
        items = {k: dict(id=k, client_item_id=k, size_label=s, product_id=k, product_variant_id=c, product_size_id=s,
                         source_measurements=[{}], source_measurement_snapshot=dict(
                            product_id=k, product_variant_id=c, product_size_id=s, source_measurement_count=1))
                 for k, (_, c, s) in ui.OPTIONS.items()}
        records = [dict(client_comparison_id=k, reference_client_item_id=k, result_status='COMPLETED', recommended_product_size_id='XL',
                        result_evidence={'v': 1}, authorization_snapshot={'v': 1}, fit_score=85)
                   for k in ('first', 'second')]
        self.client.rpc.return_value = []
        ui.verify(self.client, items, records)
        for invalid in [[], records[:1], records[::-1], [records[0], dict(records[1], result_status="PENDING")], [records[0], records[0]], [records[0], dict(records[1], fit_score=None)]]:
            with self.assertRaises(ui.db.Failed):
                ui.verify(self.client, items, invalid)
        items['target']['source_measurements'] = []
        with self.assertRaises(ui.db.Failed):
            ui.verify(self.client, items, records)


    def test_history_collects_two_completed_heads_and_ignores_pending_and_repeat_reads(self):
        one = dict(client_comparison_id='one', result_status='COMPLETED')
        two = dict(client_comparison_id='two', result_status='COMPLETED')
        self.client.rpc.side_effect = [[], [dict(one, result_status='PENDING')], [one], [one, dict(two, result_status='PENDING')], [two]]
        with patch.object(ui, 'exercise', return_value='PASS'), patch.object(
            ui, 'wait', side_effect=[(False, None)] * 4 + [(True, None)]
        ):
            self.assertEqual(ui.linked_history(self.client, {}, Path('.')), ('PASS', [one, two], [two]))
        self.assertEqual(self.client.rpc.call_count, 5)

    def test_repeated_product_requires_one_independent_new_request(self):
        target = ('product', 'color', 'size')
        old = dict(productId='product', variantId='color', origin='measurementsOnly',
                   decision=None, directRecordIds=[], requestId='previous')
        new = dict(old, requestId='new')
        before = {'previous': old}
        ui.verify_automatic(before, {**before, 'new': new}, target)
        for invalid in (before, {'new': new}, {'previous': new, 'new': new},
                        {**before, 'new': new, 'extra': dict(new, requestId='extra')},
                        {**before, 'new': dict(new, directRecordIds=['unrelated'])},
                        {**before, 'new': dict(new, variantId='another')},
                        {**before, 'new': dict(new, decision={'verdict': 'hold'})}):
            with self.subTest(rows=invalid), self.assertRaises(ui.db.Failed):
                ui.verify_automatic(before, invalid, target)
