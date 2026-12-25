import { prisma } from '../lib/prisma.js';

export class GuardianRepository {
  findRelationshipsForProtectedUser(protectedProfileId: string) {
    return prisma.guardianRelationship.findMany({
      where: { protectedUserId: protectedProfileId },
      include: { guardian: { include: { user: true } } },
      orderBy: { createdAt: 'desc' },
    });
  }

  findRelationshipsForGuardian(guardianProfileId: string) {
    return prisma.guardianRelationship.findMany({
      where: { guardianId: guardianProfileId },
      include: { protectedUser: { include: { user: true } } },
      orderBy: { createdAt: 'desc' },
    });
  }

  findById(id: string) {
    return prisma.guardianRelationship.findUnique({
      where: { id },
      include: {
        protectedUser: { include: { user: true } },
        guardian: { include: { user: true } },
      },
    });
  }

  /// Asks someone to be a guardian. Someone who is already connected stays
  /// connected: dropping them would mean her next SOS doesn't reach them.
  /// Someone who declined, or was removed, has to accept again.
  async invite(params: { protectedUserId: string; guardianId: string; label?: string }) {
    const relationship = await prisma.guardianRelationship.upsert({
      where: { protectedUserId_guardianId: { protectedUserId: params.protectedUserId, guardianId: params.guardianId } },
      create: params,
      update: { label: params.label },
    });
    if (relationship.status !== 'REVOKED') return relationship;
    return prisma.guardianRelationship.update({ where: { id: relationship.id }, data: { status: 'PENDING' } });
  }

  setStatus(id: string, status: 'ACTIVE' | 'REVOKED') {
    return prisma.guardianRelationship.update({ where: { id }, data: { status } });
  }

  /// Takes effect at once, also for an SOS that is already live. Returns
  /// false if she has no such guardian.
  async remove(id: string, protectedUserId: string) {
    const { count } = await prisma.guardianRelationship.deleteMany({ where: { id, protectedUserId } });
    return count > 0;
  }

  /// The set of guardians a Protected User's active SOS alert must reach —
  /// derived only from ACTIVE, explicit-authorization rows. This is the
  /// query the SOS system will call; a client can never pass guardian ids
  /// directly into an alert-send call.
  findActiveGuardiansFor(protectedProfileId: string) {
    return prisma.guardianRelationship.findMany({
      where: { protectedUserId: protectedProfileId, status: 'ACTIVE' },
      include: { guardian: { include: { user: true } } },
    });
  }
}

export const guardianRepository = new GuardianRepository();
