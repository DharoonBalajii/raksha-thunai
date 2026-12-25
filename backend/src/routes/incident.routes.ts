import { Router } from 'express';
import {
  reportIncident,
  updateIncident,
  updateIncidentStatus,
  respondToAlert,
  listMyActiveIncident,
  listAlerts,
} from '../controllers/incident.controller.js';
import { asyncHandler } from '../lib/async-handler.js';
import { perAccountRateLimit } from '../middleware/rate-limit.js';
import { requireAuth } from '../middleware/require-auth.js';

export const incidentRouter = Router();

incidentRouter.use(requireAuth);

// A live incident's location update can fire every few seconds; the
// guardian dashboard's own poll is separately bounded on its own path.
incidentRouter.use(perAccountRateLimit(60));

incidentRouter.post('/', asyncHandler(reportIncident));
incidentRouter.get('/mine', asyncHandler(listMyActiveIncident));
incidentRouter.patch('/:id', asyncHandler(updateIncident));
incidentRouter.patch('/:id/status', asyncHandler(updateIncidentStatus));
incidentRouter.patch('/:id/response', asyncHandler(respondToAlert));
incidentRouter.get('/alerts', asyncHandler(listAlerts));
