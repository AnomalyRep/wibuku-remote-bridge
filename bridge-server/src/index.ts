import http from 'http';
import express, { Request, Response } from 'express';
import { WebSocketServer, WebSocket } from 'ws';
import { v4 as uuidv4 } from 'uuid';
import Bonjour from 'bonjour-service';
import dotenv from 'dotenv';

dotenv.config();

const PORT = Number(process.env.PORT || 8787);
const BRIDGE_TOKEN = process.env.BRIDGE_TOKEN || 'wibuku-secret-token';
const REQUEST_TIMEOUT_MS = Number(process.env.REQUEST_TIMEOUT_MS || 20000);

export interface BridgeRequestPayload {
  requestId: string;
  method: string;
  url: string;
  headers?: Record<string, string>;
  body?: string | null;
}

export interface BridgeResponsePayload {
  requestId: string;
  statusCode: number;
  headers?: Record<string, string>;
  body?: string | null;
  error?: string | null;
}

const app = express();
app.use(express.json({ limit: '10mb' }));

let androidSocket: WebSocket | null = null;
const pendingRequests = new Map<
  string,
  {
    resolve: (res: BridgeResponsePayload) => void;
    reject: (err: Error) => void;
    timer: NodeJS.Timeout;
  }
>();

// Auth middleware for HTTP requests from iOS
function requireAuth(req: Request, res: Response, next: () => void) {
  const auth = req.headers['authorization'];
  const tokenHeader = req.headers['x-bridge-token'];
  const token =
    typeof auth === 'string' && auth.startsWith('Bearer ')
      ? auth.slice(7)
      : typeof tokenHeader === 'string'
        ? tokenHeader
        : '';

  if (token !== BRIDGE_TOKEN) {
    res.status(401).json({ error: 'Unauthorized: invalid bridge token' });
    return;
  }
  next();
}

// Health check endpoint (useful for Tailscale / Manual connection test)
app.get('/health', (_req: Request, res: Response) => {
  res.json({
    status: 'ok',
    androidConnected: androidSocket !== null && androidSocket.readyState === WebSocket.OPEN,
    timestamp: new Date().toISOString(),
  });
});

// Generic HTTP proxy endpoint for iOS Client
app.post('/api/request', requireAuth, async (req: Request, res: Response) => {
  if (!androidSocket || androidSocket.readyState !== WebSocket.OPEN) {
    res.status(503).json({ error: 'Android LSPosed worker is not connected' });
    return;
  }

  const { method = 'GET', url, headers = {}, body = null } = req.body || {};
  if (!url || typeof url !== 'string') {
    res.status(400).json({ error: 'Missing or invalid "url" field' });
    return;
  }

  const requestId = uuidv4();
  const payload: BridgeRequestPayload = {
    requestId,
    method: String(method).toUpperCase(),
    url,
    headers,
    body: body !== undefined && body !== null ? String(body) : null,
  };

  try {
    const response = await new Promise<BridgeResponsePayload>((resolve, reject) => {
      const timer = setTimeout(() => {
        pendingRequests.delete(requestId);
        reject(new Error(`Request timed out after ${REQUEST_TIMEOUT_MS}ms`));
      }, REQUEST_TIMEOUT_MS);

      pendingRequests.set(requestId, { resolve, reject, timer });
      androidSocket!.send(JSON.stringify(payload), (err) => {
        if (err) {
          clearTimeout(timer);
          pendingRequests.delete(requestId);
          reject(err);
        }
      });
    });

    res.status(200).json(response);
  } catch (err: any) {
    res.status(504).json({
      requestId,
      statusCode: 504,
      error: err?.message || 'Bridge gateway error',
    });
  }
});

const server = http.createServer(app);
const wss = new WebSocketServer({ server, path: '/ws/android' });

wss.on('connection', (ws, req) => {
  const token = req.headers['x-bridge-token'];
  if (token !== BRIDGE_TOKEN) {
    ws.close(1008, 'Unauthorized');
    return;
  }

  console.log('[Bridge] Android LSPosed worker connected');
  if (androidSocket && androidSocket.readyState === WebSocket.OPEN) {
    androidSocket.close(1000, 'Replaced by new Android connection');
  }
  androidSocket = ws;

  ws.on('message', (data) => {
    try {
      const msg = JSON.parse(data.toString()) as BridgeResponsePayload;
      if (msg.requestId && pendingRequests.has(msg.requestId)) {
        const pending = pendingRequests.get(msg.requestId)!;
        clearTimeout(pending.timer);
        pendingRequests.delete(msg.requestId);
        pending.resolve(msg);
      }
    } catch (e) {
      console.error('[Bridge] Failed to parse message from Android:', e);
    }
  });

  ws.on('close', () => {
    console.log('[Bridge] Android LSPosed worker disconnected');
    if (androidSocket === ws) {
      androidSocket = null;
    }
  });
});

// Advertise via mDNS/Bonjour for local Wi-Fi auto-discovery
const bonjour = new Bonjour();
bonjour.publish({
  name: 'Wibuku-Bridge',
  type: 'wibuku-bridge',
  port: PORT,
  txt: { version: '1.0.0' },
});

server.listen(PORT, '0.0.0.0', () => {
  console.log(`[Bridge] Listening on http://0.0.0.0:${PORT}`);
  console.log(`[Bridge] WebSocket endpoint: ws://0.0.0.0:${PORT}/ws/android`);
  console.log(`[Bridge] mDNS service published as _wibuku-bridge._tcp`);
});
