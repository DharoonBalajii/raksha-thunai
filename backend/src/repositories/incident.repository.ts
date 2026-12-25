import { prisma } from '../lib/prisma.js';
import type { GuardianResponse, Incident, IncidentStatus } from '@prisma/client';

const LIVE: IncidentStatus[] = ['ACTIVE', 'ACKNOWLEDGED', 'RESPONDING'];

export const isLive = (incident: Incident) => LIVE.includes(incident.status);

const linkedTo = (guardianId: string) => ({
  guardianRelationships: { some: { guardianId, status: 'ACTIVE' as const } },
});

export class IncidentRepository {
  create(params: {
    id?: string;
    startedAt?: Date;
    protectedUserId: string;
    threatType: string;
    aiSummary?: string;
    latitude?: number;
    longitude?: number;
    locationAt?: Date;
    locationAccuracy?: number;
    batteryPercent?: number;
  }) {
    return prisma.incident.create({
      data: {
        id: params.id,
        createdAt: params.startedAt,
        protectedUserId: params.protectedUserId,
        threatType: params.threatType,
        aiSummary: params.aiSummary,
        latitude: params.latitude,
        longitude: params.longitude,
        locationAt: params.latitude !== undefined ? (params.locationAt ?? new Date()) : undefined,
        locationAccuracy: params.locationAccuracy,
        batteryPercent: params.batteryPercent,
        lastContactAt: new Date(),
      },
    });
  }

  findById(id: string) {
    return prisma.incident.findUnique({ where: { id } });
  }

  /// A report from her phone. Always counts as contact, even with nothing
  /// new in it.
  async update(
    incident: Incident,
    params: {
      threatType?: string;
      aiSummary?: string;
      latitude?: number;
      longitude?: number;
      locationAt?: Date;
      locationAccuracy?: number;
      batteryPercent?: number;
    },
  ) {
    const hasLocation = params.latitude !== undefined && params.longitude !== undefined;
    const updated = await prisma.incident.update({
      where: { id: incident.id },
      data: {
        threatType: params.threatType,
        aiSummary: params.aiSummary,
        latitude: params.latitude,
        longitude: params.longitude,
        locationAt: hasLocation ? (params.locationAt ?? new Date()) : undefined,
        locationAccuracy: hasLocation ? (params.locationAccuracy ?? null) : undefined,
        batteryPercent: params.batteryPercent,
        lastContactAt: new Date(),
      },
    });
    // Something new was said, so "she's safe" may no longer be true. This
    // puts the alert back in front of whoever had set it aside.
    if (params.aiSummary !== undefined && params.aiSummary !== incident.aiSummary) {
      await prisma.incidentResponse.updateMany({
        where: { incidentId: incident.id, response: 'SAFE' },
        data: { response: 'SEEN' },
      });
    }
    return updated;
  }

  /// Ends an SOS. If its first report hasn't arrived yet, it is recorded as
  /// already over, so that a report still on its way can't open it.
  end(id: string, protectedUserId: string, status: 'RESOLVED' | 'CANCELLED', endedAt = new Date()) {
    return prisma.incident.upsert({
      where: { id },
      create: { id, protectedUserId, threatType: 'unknown', status, createdAt: endedAt, resolvedAt: endedAt },
      update: { status, resolvedAt: endedAt },
    });
  }

  setResponse(incidentId: string, guardianId: string, response: GuardianResponse) {
    return prisma.incidentResponse.upsert({
      where: { incidentId_guardianId: { incidentId, guardianId } },
      create: { incidentId, guardianId, response },
      update: { response },
    });
  }

  /// Everyone who can see this SOS, with what each has said about it.
  findGuardiansWithResponses(incident: { id: string; protectedUserId: string }) {
    return prisma.guardianRelationship.findMany({
      where: { protectedUserId: incident.protectedUserId, status: 'ACTIVE' },
      include: { guardian: { include: { user: true, responses: { where: { incidentId: incident.id } } } } },
      orderBy: { createdAt: 'asc' },
    });
  }

  findActiveOwnIncident(protectedProfileId: string) {
    return prisma.incident.findFirst({
      where: { protectedUserId: protectedProfileId, status: { in: LIVE } },
      orderBy: { createdAt: 'desc' },
    });
  }

  /// The live SOS alerts a guardian is authorized to see: only those of
  /// people who have an ACTIVE (not pending/revoked) relationship with them.
  async findAlertsForGuardian(guardianProfileId: string) {
    const live = await prisma.incident.findMany({
      where: { status: { in: LIVE }, protectedUser: linkedTo(guardianProfileId) },
      include: { protectedUser: { include: { user: true } } },
      orderBy: { createdAt: 'desc' },
    });
    // A lost or wiped phone never ends its SOS. Once she has started another
    // one since that phone was last heard from, the old one is out of date.
    // Her newest SOS is never left out, whatever the clocks involved say.
    const newest = await prisma.incident.findMany({
      where: { protectedUserId: { in: live.map((incident) => incident.protectedUserId) } },
      orderBy: { createdAt: 'desc' },
      distinct: ['protectedUserId'],
      select: { id: true, protectedUserId: true, createdAt: true },
    });
    const newestOf = new Map(newest.map((incident) => [incident.protectedUserId, incident]));
    return live.filter((incident) => {
      const latest = newestOf.get(incident.protectedUserId);
      return !latest || latest.id === incident.id || latest.createdAt <= incident.lastContactAt;
    });
  }

  /// Ones that ended lately, so an alert never just disappears on a guardian.
  findRecentlyEndedForGuardian(guardianProfileId: string, since: Date) {
    return prisma.incident.findMany({
      where: {
        status: { in: ['RESOLVED', 'CANCELLED'] },
        resolvedAt: { gte: since },
        protectedUser: linkedTo(guardianProfileId),
      },
      include: { protectedUser: { include: { user: true } } },
      orderBy: { resolvedAt: 'desc' },
      take: 10,
    });
  }

  async isGuardianOf(guardianProfileId: string, protectedUserId: string) {
    const link = await prisma.guardianRelationship.findFirst({
      where: { guardianId: guardianProfileId, protectedUserId, status: 'ACTIVE' },
    });
    return link !== null;
  }
}

export const incidentRepository = new IncidentRepository();
