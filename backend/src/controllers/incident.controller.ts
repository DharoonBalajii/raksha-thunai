import type { Incident } from '@prisma/client';
import type { Request, Response } from 'express';
import { incidentRepository, isLive } from '../repositories/incident.repository.js';
import { userRepository } from '../repositories/user.repository.js';
import {
  incidentIdSchema,
  reportIncidentSchema,
  updateIncidentSchema,
  updateIncidentStatusSchema,
  respondToAlertSchema,
} from '../validation/incident.schemas.js';
import { HttpError } from '../middleware/error-handler.js';

async function requireProtectedProfile(clerkUserId: string) {
  const user = await userRepository.findByClerkUserId(clerkUserId);
  if (!user?.protectedProfile) {
    throw new HttpError(403, 'Only a Protected-role account can report an incident');
  }
  return user.protectedProfile;
}

async function requireGuardianProfile(clerkUserId: string) {
  const user = await userRepository.findByClerkUserId(clerkUserId);
  if (!user?.guardianProfile) {
    throw new HttpError(403, 'Only a Guardian-role account can respond to alerts');
  }
  return user.guardianProfile;
}

/// Her phone reports in every few seconds during an SOS. The reply is how it
/// learns who is linked to her and what each of them has said.
async function replyToHerPhone(res: Response, httpStatus: number, incident: Incident) {
  const guardians = await incidentRepository.findGuardiansWithResponses(incident);
  res.status(httpStatus).json({
    incidentId: incident.id,
    status: incident.status,
    guardians: guardians.map(({ label, guardian }) => ({
      name: label,
      phoneNumber: guardian.user.phoneNumber,
      response: guardian.responses[0]?.response ?? null,
      respondedAt: guardian.responses[0]?.updatedAt ?? null,
    })),
  });
}

export async function reportIncident(req: Request, res: Response) {
  const input = reportIncidentSchema.parse(req.body);
  const protectedProfile = await requireProtectedProfile(req.clerkUserId!);

  const existing = input.id ? await incidentRepository.findById(input.id) : null;
  if (existing) {
    if (existing.protectedUserId !== protectedProfile.id) {
      throw new HttpError(409, 'This incident id is already in use');
    }
    await replyToHerPhone(res, 200, await incidentRepository.update(existing, input));
    return;
  }

  const incident = await incidentRepository.create({
    protectedUserId: protectedProfile.id,
    ...input,
  });
  await replyToHerPhone(res, 201, incident);
}

export async function updateIncident(req: Request, res: Response) {
  const input = updateIncidentSchema.parse(req.body);
  const protectedProfile = await requireProtectedProfile(req.clerkUserId!);

  const incident = await incidentRepository.findById(req.params.id!);
  if (!incident || incident.protectedUserId !== protectedProfile.id) {
    throw new HttpError(404, 'Incident not found');
  }

  await replyToHerPhone(res, 200, await incidentRepository.update(incident, input));
}

export async function updateIncidentStatus(req: Request, res: Response) {
  const { status, endedAt } = updateIncidentStatusSchema.parse(req.body);
  const protectedProfile = await requireProtectedProfile(req.clerkUserId!);

  const { data: id } = incidentIdSchema.safeParse(req.params.id);
  const incident = id ? await incidentRepository.findById(id) : null;
  if (!id || (incident && incident.protectedUserId !== protectedProfile.id)) {
    throw new HttpError(404, 'Incident not found');
  }

  const ended = await incidentRepository.end(id, protectedProfile.id, status, endedAt);
  res.status(200).json({ incidentId: ended.id, status: ended.status });
}

export async function respondToAlert(req: Request, res: Response) {
  const { response } = respondToAlertSchema.parse(req.body);
  const guardianProfile = await requireGuardianProfile(req.clerkUserId!);

  const incident = await incidentRepository.findById(req.params.id!);
  if (!incident) {
    throw new HttpError(404, 'Incident not found');
  }
  // Checked against the relationship itself rather than trusting that the
  // client only ever shows alerts it was actually given.
  if (!(await incidentRepository.isGuardianOf(guardianProfile.id, incident.protectedUserId))) {
    throw new HttpError(403, 'Not authorized for this incident');
  }
  if (!isLive(incident)) {
    throw new HttpError(409, 'This SOS has already ended.');
  }

  await incidentRepository.setResponse(incident.id, guardianProfile.id, response);
  res.status(200).json({ incidentId: incident.id, response });
}

export async function listMyActiveIncident(req: Request, res: Response) {
  const protectedProfile = await requireProtectedProfile(req.clerkUserId!);
  const incident = await incidentRepository.findActiveOwnIncident(protectedProfile.id);
  res.status(200).json({ incident: incident ? { incidentId: incident.id, status: incident.status } : null });
}

const ENDED_SHOWN_FOR_MS = 12 * 60 * 60_000;

export async function listAlerts(req: Request, res: Response) {
  const guardianProfile = await requireGuardianProfile(req.clerkUserId!);
  const now = new Date();
  const [alerts, ended] = await Promise.all([
    incidentRepository.findAlertsForGuardian(guardianProfile.id),
    incidentRepository.findRecentlyEndedForGuardian(guardianProfile.id, new Date(now.getTime() - ENDED_SHOWN_FOR_MS)),
  ]);
  const responses = await Promise.all(alerts.map((alert) => incidentRepository.findGuardiansWithResponses(alert)));

  res.status(200).json({
    // So that "2 min ago" is right on a phone whose clock is wrong.
    now,
    alerts: alerts.map((alert, i) => {
      const answered = responses[i]!.flatMap(({ label, guardian }) =>
        guardian.responses.map((r) => ({ guardianId: guardian.id, name: label, response: r.response, respondedAt: r.updatedAt })),
      );
      return {
        incidentId: alert.id,
        threatType: alert.threatType,
        aiSummary: alert.aiSummary,
        latitude: alert.latitude,
        longitude: alert.longitude,
        locationAt: alert.locationAt,
        locationAccuracy: alert.locationAccuracy,
        batteryPercent: alert.batteryPercent,
        protectedPhoneNumber: alert.protectedUser.user.phoneNumber,
        protectedDisplayName: alert.protectedUser.displayName,
        createdAt: alert.createdAt,
        lastContactAt: alert.lastContactAt,
        myResponse: answered.find((r) => r.guardianId === guardianProfile.id)?.response ?? null,
        // By the name she gave them. Guardians may not know each other, so
        // their numbers stay private.
        otherResponses: answered
          .filter((r) => r.guardianId !== guardianProfile.id)
          .map(({ name, response, respondedAt }) => ({ name, response, respondedAt })),
      };
    }),
    ended: ended.map((incident) => ({
      incidentId: incident.id,
      status: incident.status,
      endedAt: incident.resolvedAt,
      protectedPhoneNumber: incident.protectedUser.user.phoneNumber,
      protectedDisplayName: incident.protectedUser.displayName,
    })),
  });
}
