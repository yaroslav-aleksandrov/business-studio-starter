import os, ssl, http.client, json, base64, socket, urllib.parse, secrets
ctx=ssl.create_default_context(cafile=os.environ['XDG_DATA_HOME']+'/caddy/pki/authorities/local/root.crt')
origin='https://127.0.0.1:3444'
headers={'Content-Type':'application/json','Origin':origin,'Sec-Fetch-Site':'same-origin'}
def request(path, method='GET', h=None, body=None):
    c=http.client.HTTPSConnection('127.0.0.1',3444,context=ctx,timeout=8)
    c.request(method,path,body,h or {})
    r=c.getresponse()
    result=(r.status,dict(r.getheaders()),r.read())
    c.close()
    return result
def expect(path, status, **kw):
    r=request(path,**kw)
    assert r[0]==status,(path.split('?')[0],r[0],status,r[2][:250] if 'login' not in path else '')
    return r
def seed_test_account():
    pw=secrets.token_urlsafe(27)
    payload=json.dumps(dict(username='demo-studio',password=pw))
    local=http.client.HTTPConnection('127.0.0.1',4101,timeout=8)
    local.request('POST','/api/auth/register',payload,{'Content-Type':'application/json'})
    r=local.getresponse()
    status=r.status
    r.read()
    local.close()
    assert status==200,('isolated registration',status)
    return payload

valid=seed_test_account()
wrong=json.dumps(dict(username='demo-studio',password=secrets.token_urlsafe(27)))
assert b'CloudCLI' in expect('/',200)[2]
assert json.loads(expect('/api/auth/status',200)[2])['needsSetup'] is False
expect('/api/auth/user',401)
expect('/api/projects',401)
expect('/api/auth/register',404,method='POST',h=headers,body=valid)
expect('/api/auth/login',403,method='POST',h={**headers,'Origin':'https://example.test'},body=valid)
expect('/api/auth/login',401,method='POST',h=headers,body=wrong)
reply=expect('/api/auth/login',200,method='POST',h=headers,body=valid)
set_cookie=reply[1]['Set-Cookie']
assert all(a in set_cookie for a in ('HttpOnly','Secure','SameSite=Lax'))
cookie=set_cookie.split(';')[0]
token=json.loads(reply[2])['token']
authorization='Bearer '+token
expect('/api/auth/user',401,h={'Cookie':cookie})
expect('/api/auth/user',401,h={'Authorization':authorization})
expect('/api/auth/user',401,h={'Cookie':cookie+'x','Authorization':authorization})
expect('/api/auth/user',200,h={'Cookie':cookie,'Authorization':authorization})
expect('/api/projects',200,h={'Cookie':cookie,'Authorization':authorization})
def ws(path,cookie=None):
    raw=socket.create_connection(('127.0.0.1',3444),timeout=7)
    with ctx.wrap_socket(raw,server_hostname='127.0.0.1') as s:
        lines=['GET '+path+' HTTP/1.1','Host: 127.0.0.1:3444','Connection: Upgrade','Upgrade: websocket','Sec-WebSocket-Version: 13','Sec-WebSocket-Key: '+base64.b64encode(os.urandom(16)).decode(),'Origin: '+origin]
        if cookie: lines.append('Cookie: '+cookie)
        s.sendall(('\r\n'.join(lines)+'\r\n\r\n').encode())
        return int(s.makefile('rb').readline().split()[1])
r=ws('/ws'); assert r==401,('anonymous websocket',r)
p='/ws?token='+urllib.parse.quote(token)
r=ws(p); assert r==401,('JWT only websocket',r)
r=ws(p,cookie); assert r==101,('authenticated websocket',r)
print('PASS: native CloudCLI 1.37.13, one credential check creates both sessions; anonymous/cookie-only/token-only denied, authenticated protected API and WebSocket allowed.')
