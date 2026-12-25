import { Router } from 'express';
import multer from 'multer';
import { analyzeVoice, analyzeText, assessAmbient } from '../controllers/ai.controller.js';
import { asyncHandler } from '../lib/async-handler.js';
import { perAccountRateLimit } from '../middleware/rate-limit.js';
import { requireAuth } from '../middleware/require-auth.js';

export const aiRouter = Router();

// Every call here is paid for, so it needs an account. Checked before the
// upload is read.
aiRouter.use(requireAuth);

// Ambient monitoring alone can call this every ~8s per active incident;
// generous enough for real use, still bounded against abuse.
aiRouter.use(perAccountRateLimit(30));

// In-memory storage: clips are short (a few seconds) and only ever held
// long enough to forward to Sarvam, never written to disk.
const upload = multer({ storage: multer.memoryStorage(), limits: { fileSize: 10 * 1024 * 1024 } });

aiRouter.post('/voice', upload.single('audio'), asyncHandler(analyzeVoice));
aiRouter.post('/text', asyncHandler(analyzeText));
aiRouter.post('/ambient', upload.single('audio'), asyncHandler(assessAmbient));
