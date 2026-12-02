#!/usr/bin/env python3
"""The checks of the shop example (examples/shop/server.roc) over HTTP.

Usage: shop_http.py PORT

The server runs on 127.0.0.1:PORT, on a database where its migrations ran
and that has no rows (scripts/examples.sh postgres makes one). Each check sends
one request and compares the status and the JSON body with what they must be.
Prints one line per check, `ok` or `FAIL`, and exits 1 when one fails. Every
request has a time limit of 10 s.
"""
import json
import sys
import time
import urllib.error
import urllib.request

PORT = int(sys.argv[1])
BASE = 'http://127.0.0.1:%d' % PORT


def send(method, path, body=None):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(BASE + path, data=data, method=method)
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            status, text = r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        status, text = e.code, e.read().decode()
    try:
        return status, json.loads(text)
    except ValueError:
        return status, text


def wait_for_server():
    for _ in range(300):
        try:
            send('GET', '/no-such-path')
            return
        except (urllib.error.URLError, ConnectionError):
            time.sleep(0.1)
    print('FAIL  the server did not answer on port %d' % PORT)
    sys.exit(1)


failed = 0


def check(name, method, path, body, status, want=None, test=None):
    """`want`: the whole JSON body; `test`: a function of it (for bodies with times)."""
    global failed
    got_status, got = send(method, path, body)
    good = got_status == status and (want is None or got == want) and (test is None or test(got))
    if good:
        print('ok    %s' % name)
    else:
        failed += 1
        print('FAIL  %s: got %d %s, want %d %s' % (name, got_status, json.dumps(got), status, json.dumps(want)))
    return got


def product(sku, name, category, price, stock, barcode=None):
    p = {'sku': sku, 'name': name, 'category': category, 'price': price, 'stock': stock}
    if barcode is not None:
        p['barcode'] = barcode
    return p


def error(got):
    return isinstance(got, dict) and set(got) == {'error'}


wait_for_server()

# Products: inserts, an upsert on the sku, and the unique index on the barcode.
check('a product with a barcode', 'PUT', '/products', product('MUG-1', 'Mug', 'kitchen', 900, 10, '4006381333931'), 200, {'id': 1, 'stock': 10})
check('a product with no barcode', 'PUT', '/products', product('PAN-1', 'Pan', 'kitchen', 2500, 3), 200, {'id': 2, 'stock': 3})
check('another product with a barcode', 'PUT', '/products', product('TEA-1', 'Green tea', 'pantry', 450, 20, '5000112637922'), 200, {'id': 3, 'stock': 20})
check('another product with no barcode (many rows have none)', 'PUT', '/products', product('JAM-1', 'Jam', 'pantry', 300, 8), 200, {'id': 4, 'stock': 8})
check('the same sku again: an upsert, the stock grows', 'PUT', '/products', product('MUG-1', 'Mug, blue', 'kitchen', 950, 5), 200, {'id': 1, 'stock': 15})
check('a barcode that another product has: 409 that names the barcode (unique_index)', 'PUT', '/products', product('CUP-1', 'Cup', 'kitchen', 700, 1, '4006381333931'), 409, {'error': 'the barcode is taken'})
check('the barcode of another product again: 409 that names the barcode', 'PUT', '/products', product('POT-1', 'Pot', 'kitchen', 3000, 1, '5000112637922'), 409, {'error': 'the barcode is taken'})
check('a bad body: 400', 'PUT', '/products', {'sku': 'X'}, 400, test=error)
# PostgreSQL refuses a byte 0 in a text value: not the client's kind of
# error, so a 500 with a generic body; the error's text goes to the server's
# log only (scripts/examples.sh looks for it there).
check('an unexpected error: 500 with a generic body, no detail', 'PUT', '/products', product('NUL-1', 'a\u0000b', 'kitchen', 100, 1), 500, {'error': 'internal error'})
mug = {'id': 1, 'sku': 'MUG-1', 'name': 'Mug, blue', 'category': 'kitchen', 'price': 950, 'stock': 15, 'barcode': '4006381333931'}
tea = {'id': 3, 'sku': 'TEA-1', 'name': 'Green tea', 'category': 'pantry', 'price': 450, 'stock': 20, 'barcode': '5000112637922'}
jam = {'id': 4, 'sku': 'JAM-1', 'name': 'Jam', 'category': 'pantry', 'price': 300, 'stock': 8}
pan = {'id': 2, 'sku': 'PAN-1', 'name': 'Pan', 'category': 'kitchen', 'price': 2500, 'stock': 3}
check('page 1 by name, and the number of all products', 'GET', '/products?page=1', None, 200, {'rows': [tea, jam, mug], 'total': 4})
check('page 2', 'GET', '/products?page=2', None, 200, {'rows': [pan], 'total': 4})
check('page 0: 400', 'GET', '/products?page=0', None, 400, test=error)
check('a product by its barcode', 'GET', '/products/barcode?code=5000112637922', None, 200, tea)
check('a barcode that no product has: 404', 'GET', '/products/barcode?code=1', None, 404, test=error)

# Customers.
check('a customer', 'POST', '/customers', {'email': 'ann@example.com', 'name': 'Ann'}, 201, {'id': 1})
check('another customer', 'POST', '/customers', {'email': 'bob@example.com', 'name': 'Bob'}, 201, {'id': 2})
check('a taken email: 409 that names the email (unique)', 'POST', '/customers', {'email': 'ann@example.com', 'name': 'Ann again'}, 409, {'error': 'the email is taken'})

# Orders: each one a transaction.
check('an order of two lines', 'POST', '/orders', {'customer': 1, 'lines': [{'sku': 'MUG-1', 'qty': 2}, {'sku': 'TEA-1', 'qty': 3}]}, 201, {'id': 1, 'total': 2 * 950 + 3 * 450})
check('an order of one line', 'POST', '/orders', {'customer': 2, 'lines': [{'sku': 'JAM-1', 'qty': 1}]}, 201, {'id': 2, 'total': 300})
check('a later order of the first customer', 'POST', '/orders', {'customer': 1, 'lines': [{'sku': 'PAN-1', 'qty': 1}]}, 201, {'id': 3, 'total': 2500})
check('a line that is short: 409', 'POST', '/orders', {'customer': 2, 'lines': [{'sku': 'MUG-1', 'qty': 1}, {'sku': 'PAN-1', 'qty': 5}]}, 409, test=error)
check('the short order took nothing: the stock of its first line is back', 'GET', '/products/barcode?code=4006381333931', None, 200, test=lambda p: p.get('stock') == 13)
check('a customer that does not exist: 409, and nothing taken', 'POST', '/orders', {'customer': 99, 'lines': [{'sku': 'JAM-1', 'qty': 1}]}, 409, test=error)
check('an order with no lines: 400', 'POST', '/orders', {'customer': 1, 'lines': []}, 400, test=error)
check('the stock after the orders', 'GET', '/products?page=1', None, 200, test=lambda p: [r['stock'] for r in p['rows']] == [17, 7, 13])
check('the orders of a customer, newest first, with their lines', 'GET', '/orders?customer=1', None, 200, test=lambda os: [(o['id'], o['total']) for o in os] == [(3, 2500), (1, 3250)] and all(o['placed'].endswith('+00:00') for o in os)
      and [o['lines'] for o in os] == [[{'product': 2, 'qty': 1, 'price': 2500}], [{'product': 1, 'qty': 2, 'price': 950}, {'product': 3, 'qty': 3, 'price': 450}]])
check('a customer with no orders: no rows', 'GET', '/orders?customer=99', None, 200, [])
check('the latest order of each customer (DISTINCT ON)', 'GET', '/orders/latest', None, 200, [
    {'customer': 1, 'name': 'Ann', 'order': 3, 'total': 2500},
    {'customer': 2, 'name': 'Bob', 'order': 2, 'total': 300},
])
check('best sellers, ranked within each category (a window function)', 'GET', '/best-sellers', None, 200, [
    {'category': 'kitchen', 'name': 'Mug, blue', 'units': 2, 'rank': 1},
    {'category': 'kitchen', 'name': 'Pan', 'units': 1, 'rank': 2},
    {'category': 'pantry', 'name': 'Green tea', 'units': 3, 'rank': 1},
    {'category': 'pantry', 'name': 'Jam', 'units': 1, 'rank': 2},
])
check('a path that does not exist: 404', 'GET', '/nope', None, 404, test=error)

if failed:
    print('%d shop checks failed' % failed)
    sys.exit(1)
print('all shop checks passed')
