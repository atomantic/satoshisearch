import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createRequire } from 'node:module';

// Exercise the cookie implementation SvelteKit actually resolves, including if
// npm later nests it under Kit instead of hoisting it to the application root.
const { parseCookie, stringifySetCookie } = createRequire(import.meta.resolve('@sveltejs/kit'))('cookie');

test('cookie serialization rejects attribute injection (GHSA-pxg6-pf52-xh8x)', () => {
  assert.throws(() => stringifySetCookie({ name: 'session=x; admin', value: 'value' }), /name is invalid/);
  assert.throws(
    () => stringifySetCookie({ name: 'session', value: 'value', path: '/; SameSite=None' }),
    /path is invalid/
  );
  assert.throws(
    () => stringifySetCookie({ name: 'session', value: 'value', domain: 'example.test; Secure' }),
    /domain is invalid/
  );
});

test('cookie serialization preserves encoding and SvelteKit cookie options', () => {
  const value = 'value with spaces;=';
  const header = stringifySetCookie({
    name: 'session',
    value,
    domain: '.example.test',
    path: '/settings',
    httpOnly: true,
    secure: true,
    sameSite: 'lax',
    maxAge: 3600
  });
  assert.equal(
    header,
    'session=value%20with%20spaces%3B%3D; Max-Age=3600; Domain=.example.test; Path=/settings; HttpOnly; Secure; SameSite=Lax'
  );
  assert.deepEqual({ ...parseCookie(header.split(';')[0]) }, { session: value });
  assert.equal(
    stringifySetCookie({ name: 'session', value: '', path: '/', maxAge: 0 }),
    'session=; Max-Age=0; Path=/'
  );
});

test('cookie parsing preserves the first value and supports custom decoding', () => {
  assert.deepEqual({ ...parseCookie('session=first; session=second; encoded=hello%20world') }, {
    session: 'first',
    encoded: 'hello world'
  });
  assert.equal(
    parseCookie('encoded=hello%20world', { decode: (value: string) => value }).encoded,
    'hello%20world'
  );
});
