"""Authenticated simulator journey, restricted to the empty dedicated QA user B."""
from concurrent.futures import ThreadPoolExecutor, wait
import os
import uuid

import release_qa as qa
import release_qa_db as db


def exercise(report, out, stage):
    """Keep SDK credentials in the unit test host. Launch the regular QA app separately."""
    tag, selector = {
        'start': ('session-start', 'FitMatchTests/FitMatchReleaseUISessionTests/testStartSession'),
        'end': ('session-end', 'FitMatchTests/FitMatchReleaseUISessionTests/testEndSession'),
        'manual': ('ui-manual', 'FitMatchUITests/FitMatchGateJourneyUITests/testManualLifecycle'),
        'linked': ('ui-linked', 'FitMatchUITests/FitMatchGateJourneyUITests/testLinkedComparisonJourney'),
    }[stage]
    simulator = report['simulator']['udid']
    if not simulator or simulator != os.environ.get('CODEX_SIMULATOR_ID'):
        raise db.Blocked('Shared simulator wrapper required')
    env = {k: v for k, v in os.environ.items()
           if not k.startswith(('TEST_RUNNER_', 'FITMATCH_QA_DB_'))}
    if stage in ('start', 'end'):
        for key, value in os.environ.items():
            if key.startswith('FITMATCH_QA_DB_'):
                env['TEST_RUNNER_' + key] = value
        env.update(TEST_RUNNER_FITMATCH_QA_UI_SESSION='1',
                   TEST_RUNNER_FITMATCH_QA_AUTH_RUN_ID=str(uuid.uuid4()),
                   TEST_RUNNER_FITMATCH_QA_AUTH_OUTPUT=str(out / (tag + '.json')))
    else:
        env['TEST_RUNNER_FITMATCH_EMPTY_QA_JOURNEY'] = '1'
    bundle = out / (tag + '.xcresult')
    cmd = ['xcodebuild', '-quiet', '-project', 'FitMatch.xcodeproj', '-scheme', 'FitMatch-QA',
           '-configuration', 'Debug-QA', '-destination', 'platform=iOS Simulator,id=' + simulator,
           '-derivedDataPath', env.get('FITMATCH_QA_DERIVED_DATA', '/tmp/FitMatchEnvironmentBuild'),
           '-disableAutomaticPackageResolution', '-parallel-testing-enabled', 'NO', 'ONLY_ACTIVE_ARCH=YES',
           '-only-testing:' + selector, '-resultBundlePath', str(bundle), 'test-without-building']
    code = qa.logged(cmd, out / (tag + '.log'), 600, env)
    summary, tree = qa.test_results(bundle, out, tag)
    status = qa.xcode_status(code, summary)
    if status == 'PASS' and (summary.get('passedTests') != 1 or
                             qa.matched_test_status(tree, selector.split('/', 1)[1]) != 'PASS'):
        status = 'BLOCKED'
    qa.item(report, 'gate.' + tag, status, selector + ' exit=' + str(code))
    return status


# This is a fixed acceptance case, not a best-effort product search.
OPTIONS = {
    'first': ('E487688', '31', 'XL'),
    'second': ('E487688', '31', '3XL'),
    'target': ('E492561', '19', 'XXL'),
}


def product_keys(client):
    keys = {}
    for role, (product, color, size) in OPTIONS.items():
        runtime = client.rpc('B', 'get_product_runtime',
                             {'p_source_code': 'uniqlo', 'p_source_product_key': product})
        variants = [v for v in runtime['variants'] if v['source_variant_key'] == color]
        if len(variants) != 1:
            raise db.Blocked('No exact acceptance color')
        sizes = [s for s in variants[0]['sizes'] if s['size_label'] == size]
        if len(sizes) != 1:
            raise db.Blocked('No exact acceptance size')
        keys[role] = (runtime['product']['id'], variants[0]['id'], sizes[0]['id'])
    return keys


def empty(client):
    return not db.list_rows(client, 'B') and client.rpc('B', 'comparison_history', {}) == []


def saved_analyses(client):
    # The dedicated account may have older automatic requests. Read, never reset them.
    rows = {}
    while True:
        page = client.request('B', '/rest/v1/rpc/fitmatch_fit_history_v2', {'p_offset': len(rows)})
        db.require(isinstance(page, list), 'Expected automatic history array')
        for row in page:
            key = str(uuid.UUID(row['requestId']))
            db.require(row['ownerId'].lower() == client.config['users']['B']['id'] and key not in rows,
                       'Foreign or repeated automatic analysis')
            rows[key] = row
        if not page:
            return rows


def verify_automatic(before, after, target):
    db.require(all(after.get(key) == row for key, row in before.items()), 'Older analysis changed')
    new = after.keys() - before.keys()
    db.require(len(new) == 1, 'Expected exactly one independently saved automatic request')
    result = after[new.pop()]
    db.require((result['productId'], result['variantId']) == target[:2]
               and result['origin'] == 'measurementsOnly' and result['decision'] is None
               and result['directRecordIds'] == [], 'Automatic request or direct linkage mismatch')


def exact_items(client, keys):
    result = {}
    for row in db.list_rows(client, 'B'):
        source = row['source_product_key']
        ids = (row['product_id'], row['product_variant_id'], row['product_size_id'])
        matches = [name for name, expected in keys.items() if OPTIONS[name][0] == source and expected == ids]
        db.require(len(matches) == 1, 'Unexpected option, automatic cleanup refused')
        role = matches[0]
        db.require(row['source_code'] == 'uniqlo' and role not in result,
                   'Unexpected Closet identity, automatic cleanup refused')
        fresh = db.exact_row(client, 'B', row['id'])
        db.require(fresh is not None and fresh['client_item_id'] == row['client_item_id']
                   and all(fresh[k] == row[k] for k in ('product_id','product_variant_id','product_size_id')),
                   'Fresh Closet identity mismatch')
        result[role] = fresh
    return result


def linked_history(client, report, out):
    # The history RPC exposes only the current completed head per product.
    # Observe both selections while the unaided app runs, without a service key.
    observed = {}
    with ThreadPoolExecutor(max_workers=1) as pool:
        task = pool.submit(exercise, report, out, 'linked')
        while True:
            done, _ = wait([task], timeout=4)
            heads = client.rpc('B', 'comparison_history', {})
            db.require(isinstance(heads, list), 'Expected a history array')
            completed = [h for h in heads if h['result_status'] == 'COMPLETED']
            db.require(len(completed) <= 1, 'More than one completed target in dedicated account')
            for head in completed:
                observed[head['client_comparison_id']] = head
            if done:
                return task.result(), list(observed.values()), heads


def direct_history(client, items, keys, records=None):
    if records is None:
        records = client.rpc('B', 'comparison_history', {})
    refs = {item['client_item_id'] for k, item in items.items() if k != 'target'}
    for row in records:
        db.require((row['target_product_id'], row['target_variant_id']) == keys['target'][:2]
                   and row['reference_client_item_id'] in refs, 'Unrelated history, cleanup refused')
    return records


def verify(client, items, histories):
    db.require(set(items) == set(OPTIONS), 'Expected the two choices and registered target')
    for product, row in items.items():
        snap = row['source_measurement_snapshot']
        db.require(row['size_label'] == OPTIONS[product][2] and snap['source_measurement_count'] > 0
                   and snap['source_measurement_count'] == len(row['source_measurements'])
                   and all(row[k] == snap[k] for k in ('product_id', 'product_variant_id', 'product_size_id')),
                   'Exact original measurement snapshot missing')
        db.require(db.exact_row(client, 'A', row['id']) is None, 'Foreign Closet access')
    db.require(len(histories) == 2 and len({h['client_comparison_id'] for h in histories}) == 2
               and [h['reference_client_item_id'] for h in histories] ==
                   [items[role]['client_item_id'] for role in ('first', 'second')]
               and all(h['result_status'] == 'COMPLETED' for h in histories)
               and all(h['recommended_product_size_id'] and h['result_evidence']
                       and h['authorization_snapshot'] and h['fit_score'] is not None for h in histories),
               'Two separate, approved direct comparisons required')


def cleanup(client, items, histories, out):
    # Only exact identities from the verified, previously empty dedicated account.
    ids = [row['client_comparison_id'] for row in histories]
    db.write_json(out / 'ui-ledger.json', {'items': [i['id'] for i in items.values()], 'direct': ids})
    if ids:
        client.rpc('B', 'hide_comparison_history', {'p_client_comparison_ids': ids})
    for row in items.values():
        current = db.exact_row(client, 'B', row['id'])
        db.require(current == row, 'Unexpected concurrent Closet change, cleanup refused')
        receipt = client.rpc('B', 'delete_closet_item', {'p_closet_item_id': row['id']})
        db.require(receipt['closet_item_id'] == row['id'] and receipt['deleted_at'], 'Missing deletion receipt')
    db.require(empty(client), 'Dedicated active Closet or direct history was not restored')


def run(report, out):
    if os.environ.get('FITMATCH_QA_EMPTY_USER_B_UI') != '1':
        raise db.Blocked('Dedicated empty account B must be explicitly reserved for UI tests')
    client = db.Client(db.validate_config(os.environ))
    client.authenticate()
    if not empty(client):
        raise db.Blocked('UI journey requires a dedicated empty Closet and direct history')
    product_keys(client)
    try:
        if exercise(report, out, 'start') != 'PASS':
            raise db.Blocked('QA session not established')
        if exercise(report, out, 'manual') != 'PASS' or not empty(client):
            raise db.Blocked('Manual journey incomplete, inspect exact account before retry')
        earlier = saved_analyses(client)
        linked, observed, heads = linked_history(client, report, out)
        keys = product_keys(client)
        items = exact_items(client, keys)
        histories = direct_history(client, items, keys, observed)
        direct_history(client, items, keys, heads)
        try:
            if linked != 'PASS':
                raise db.Blocked('Linked journey incomplete')
            verify(client, items, histories)
            db.require(heads == histories[-1:], 'The final visible result must use the second selection')
            verify_automatic(earlier, saved_analyses(client), keys['target'])
        finally:
            cleanup(client, items, histories, out)
    finally:
        if exercise(report, out, 'end') != 'PASS':
            raise db.Blocked('Session sign-out not confirmed')
