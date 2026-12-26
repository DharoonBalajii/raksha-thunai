import { prisma } from '../lib/prisma.js';
import type { UserRole } from '@prisma/client';

export class UserRepository {
  findByPhoneNumber(phoneNumber: string) {
    return prisma.user.findUnique({
      where: { phoneNumber },
      include: { protectedProfile: true, guardianProfile: true },
    });
  }

  findByAccountId(accountId: string) {
    return prisma.user.findUnique({
      where: { accountId },
      include: { protectedProfile: true, guardianProfile: true },
    });
  }

  /// Creates the User row plus its role-specific profile in one transaction.
  /// Only ever called from the sign-up path, right after the phone number
  /// has been checked.
  async createWithProfile(params: {
    /// Random unless given.
    accountId?: string;
    phoneNumber: string;
    role: UserRole;
  }) {
    return prisma.user.create({
      data: {
        accountId: params.accountId,
        phoneNumber: params.phoneNumber,
        role: params.role,
        ...(params.role === 'PROTECTED'
          ? { protectedProfile: { create: {} } }
          : { guardianProfile: { create: {} } }),
      },
      include: { protectedProfile: true, guardianProfile: true },
    });
  }
}

export const userRepository = new UserRepository();
