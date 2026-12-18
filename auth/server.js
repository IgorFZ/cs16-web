import http from 'node:http'
import crypto from 'node:crypto'

const PORT = Number(process.env.AUTH_PORT || 3001)
const LAUNCH_SECRET = process.env.CS16_LAUNCH_SECRET || ''
const LAUNCH_ISSUER = process.env.CS16_LAUNCH_ISSUER || ''
const SESSION_SECRET =
  process.env.CS16_SESSION_SECRET ||
  (LAUNCH_SECRET
    ? crypto.createHmac('sha256', LAUNCH_SECRET).update('cs16-session-key').digest('hex')
    : '')
const PORTAL_URL = (process.env.PORTAL_URL || 'https://example.com').replace(/\/+$/, '')
const COOKIE_NAME = 'cs16_session'
const COOKIE_SECURE = process.env.CS16_COOKIE_SECURE !== 'false'
const SESSION_TTL_SEC = Number(process.env.CS16_SESSION_TTL_SEC || 12 * 60 * 60)

if (!LAUNCH_SECRET) {
  console.error('CS16_LAUNCH_SECRET must be set')
  process.exit(1)
}

// One-time JTI replay cache (cleared automatically after expiry)
const usedJtis = new Map()
setInterval(() => {
  const now = Math.floor(Date.now() / 1000)
  for (const [jti, exp] of usedJtis.entries()) {
    if (exp <= now) usedJtis.delete(jti)
  }
}, 60_000).unref()

function base64UrlDecode(input) {
  const padded = input.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((input.length + 3) % 4)
  return Buffer.from(padded, 'base64')
}

function base64UrlEncode(buf) {
  return Buffer.from(buf).toString('base64').replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/g, '')
}

function verifyHs256Jwt(token, secret, { issuer, audience } = {}) {
  const parts = String(token || '').split('.')
  if (parts.length !== 3) throw new Error('Malformed token')
  const [headerB64, payloadB64, sigB64] = parts

  const header = JSON.parse(base64UrlDecode(headerB64).toString('utf8'))
  if (header.alg !== 'HS256') throw new Error('Unsupported alg')

  const expectedSig = crypto
    .createHmac('sha256', secret)
    .update(`${headerB64}.${payloadB64}`)
    .digest()
  const actualSig = base64UrlDecode(sigB64)
  if (actualSig.length !== expectedSig.length || !crypto.timingSafeEqual(actualSig, expectedSig)) {
    throw new Error('Invalid signature')
  }

  const payload = JSON.parse(base64UrlDecode(payloadB64).toString('utf8'))
  const now = Math.floor(Date.now() / 1000)
  if (typeof payload.exp !== 'number' || payload.exp <= now) {
    throw new Error('Token expired')
  }
  if (issuer && payload.iss !== issuer) throw new Error('Invalid issuer')
  if (audience && payload.aud !== audience) throw new Error('Invalid audience')
  return payload
}

function signHs256Jwt(payload, secret) {
  const headerB64 = base64UrlEncode(JSON.stringify({ alg: 'HS256', typ: 'JWT' }))
  const payloadB64 = base64UrlEncode(JSON.stringify(payload))
  const sig = crypto.createHmac('sha256', secret).update(`${headerB64}.${payloadB64}`).digest()
  return `${headerB64}.${payloadB64}.${base64UrlEncode(sig)}`
}

function parseCookies(req) {
  const out = {}
  const raw = req.headers.cookie || ''
  for (const part of raw.split(';')) {
    const idx = part.indexOf('=')
    if (idx === -1) continue
    const k = part.slice(0, idx).trim()
    const v = part.slice(idx + 1).trim()
    if (!k) continue
    try {
      out[k] = decodeURIComponent(v)
    } catch {
      // ignore malformed cookie
    }
  }
  return out
}

function sanitizeNick(raw) {
  const clean = String(raw || '')
    .replace(/["\\;\r\n]/g, '')
    .trim()
    .slice(0, 24)
  return clean || 'Player'
}

function getSession(req) {
  const cookies = parseCookies(req)
  const raw = cookies[COOKIE_NAME]
  if (!raw) return null
  try {
    return verifyHs256Jwt(raw, SESSION_SECRET, { issuer: 'cs16-auth', audience: 'cs16-web' })
  } catch {
    return null
  }
}

function sendJson(res, status, data) {
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'no-store',
  })
  res.end(JSON.stringify(data))
}

function sendHtmlError(res, status, title, message) {
  res.writeHead(status, {
    'Content-Type': 'text/html; charset=utf-8',
    'Cache-Control': 'no-store',
  })
  res.end(`<!doctype html>
<html lang="pt-BR">
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${title}</title>
<style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#0d0d0d;color:#f2f2f2;font-family:system-ui,sans-serif}
.card{max-width:420px;padding:28px;border:1px solid #2a2a2a;border-radius:12px;background:#161616;text-align:center}
h1{margin:0 0 10px;font-size:20px;color:#f6b265}p{margin:0 0 20px;color:#aaa;line-height:1.5;font-size:14px}
a{display:inline-block;padding:11px 20px;border-radius:8px;background:#f6b265;color:#111;font-weight:700;text-decoration:none}</style>
</head><body><div class="card"><h1>${title}</h1><p>${message}</p><a href="${PORTAL_URL}">Voltar para o portal</a></div></body></html>`)
}

const server = http.createServer((req, res) => {
  const url = new URL(req.url || '/', 'http://localhost')

  if (url.pathname === '/auth/health') {
    return sendJson(res, 200, { ok: true })
  }

  if (url.pathname === '/auth') {
    const token = url.searchParams.get('token')
    if (!token) {
      res.writeHead(302, { Location: PORTAL_URL, 'Cache-Control': 'no-store' })
      return res.end()
    }

    let payload
    try {
      payload = verifyHs256Jwt(token, LAUNCH_SECRET, { ...(LAUNCH_ISSUER ? { issuer: LAUNCH_ISSUER } : {}), audience: 'cs16-web' })
      if (payload.jti) {
        if (usedJtis.has(payload.jti)) throw new Error('Token already used')
        usedJtis.set(payload.jti, payload.exp)
      }
    } catch {
      return sendHtmlError(
        res,
        401,
        'Link expirado ou inválido',
        'Abra o Counter-Strike 1.6 novamente pela aba Jogos do portal.'
      )
    }

    const username = sanitizeNick(payload.username || payload.name)
    const now = Math.floor(Date.now() / 1000)
    const sessionToken = signHs256Jwt(
      {
        sub: String(payload.sub || username),
        username,
        name: String(payload.name || username),
        role: payload.role === 'admin' ? 'admin' : 'user',
        iss: 'cs16-auth',
        aud: 'cs16-web',
        iat: now,
        exp: now + SESSION_TTL_SEC,
      },
      SESSION_SECRET
    )

    const cookieParts = [
      `${COOKIE_NAME}=${encodeURIComponent(sessionToken)}`,
      'HttpOnly',
      'Path=/',
      'SameSite=Lax',
      `Max-Age=${SESSION_TTL_SEC}`,
    ]
    if (COOKIE_SECURE) cookieParts.push('Secure')

    res.writeHead(302, {
      'Set-Cookie': cookieParts.join('; '),
      Location: '/',
      'Cache-Control': 'no-store',
    })
    return res.end()
  }

  if (url.pathname === '/auth/verify') {
    const session = getSession(req)
    if (!session) {
      res.writeHead(401, { 'Cache-Control': 'no-store' })
      return res.end('Unauthorized')
    }
    res.writeHead(200, {
      'Cache-Control': 'no-store',
      'X-CS16-User': session.username,
      'X-CS16-Role': session.role,
    })
    return res.end('OK')
  }

  if (url.pathname === '/api/me') {
    const session = getSession(req)
    if (!session) return sendJson(res, 401, { error: 'Nao autenticado' })
    return sendJson(res, 200, {
      username: session.username,
      name: session.name,
      role: session.role,
    })
  }

  if (url.pathname === '/auth/logout') {
    const cookieParts = [`${COOKIE_NAME}=`, 'HttpOnly', 'Path=/', 'SameSite=Lax', 'Max-Age=0']
    if (COOKIE_SECURE) cookieParts.push('Secure')
    res.writeHead(302, {
      'Set-Cookie': cookieParts.join('; '),
      Location: PORTAL_URL,
      'Cache-Control': 'no-store',
    })
    return res.end()
  }

  sendJson(res, 404, { error: 'Not found' })
})

server.listen(PORT, '0.0.0.0', () => {
  console.log(`cs16-auth listening on :${PORT}`)
})
