import { Router } from 'express';
import {
  inviteGuardian,
  listMyRelationships,
  listPendingInvites,
  removeGuardian,
  respondToInvite,
  listMyProtectedUsers,
} from '../controllers/guardian.controller.js';
import { asyncHandler } from '../lib/async-handler.js';
import { perAccountRateLimit } from '../middleware/rate-limit.js';
import { requireAuth } from '../middleware/require-auth.js';

export const guardianRouter = Router();

guardianRouter.use(requireAuth);

guardianRouter.use(perAccountRateLimit(30));

guardianRouter.post('/invite', asyncHandler(inviteGuardian));
guardianRouter.get('/relationships', asyncHandler(listMyRelationships));
guardianRouter.delete('/relationships/:id', asyncHandler(removeGuardian));
guardianRouter.get('/invites', asyncHandler(listPendingInvites));
guardianRouter.post('/invites/:id/respond', asyncHandler(respondToInvite));
guardianRouter.get('/protected-users', asyncHandler(listMyProtectedUsers));
