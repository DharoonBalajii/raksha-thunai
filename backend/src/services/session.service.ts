import { createHash, randomBytes } from 'node:crypto';
import { prisma } from '../lib/prisma.js';

/// A phone that isn't used for this long has to sign in again.
const IDLE_DAYS = 180;

/// Only this is stored, so a copy of the database signs nobody in.
const hash = (token: string) => createHash('sha256').update(token).digest('hex');

const stillGood = () => ({ gt: new Date(Date.now() - IDLE_DAYS * 86_400_000) });

/// Who is signed in, kept in our own database. The app holds a long random
/// token; whoever has it is that person until they sign out.
///
/// Each of these throws if the database can't be asked. That is never the
/// same as "not signed in": the app signs people out on that answer, away
/// from their SOS button.
class SessionService {
  async create(userId: string): Promise<string> {
    const token = randomBytes(32).toString('base64url');
    await prisma.session.create({ data: { tokenHash: hash(token), userId } });
    return token;
  }

  /// The account it belongs to, or null if there is no such session.
  async accountFor(token: string): Promise<string | null> {
    const session = await prisma.session.findFirst({
      where: { tokenHash: hash(token), lastUsedAt: stillGood() },
      select: { user: { select: { accountId: true } } },
    });
    return session?.user.accountId ?? null;
  }

  /// False if it has ended. Otherwise it lasts from now again.
  async keep(token: string): Promise<boolean> {
    const { count } = await prisma.session.updateMany({
      where: { tokenHash: hash(token), lastUsedAt: stillGood() },
      data: { lastUsedAt: new Date() },
    });
    return count > 0;
  }

  async end(token: string): Promise<void> {
    await prisma.session.deleteMany({ where: { tokenHash: hash(token) } });
  }
}

export const sessionService = new SessionService();
