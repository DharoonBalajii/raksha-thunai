import { z } from 'zod';

// When something happened on the phone, which can be well before it reached
// the server. Never later than now, whatever the phone's clock says.
const pastTime = z
  .string()
  .datetime({ offset: true })
  .transform((value) => new Date(Math.min(Date.parse(value), Date.now())));

export const incidentIdSchema = z.string().uuid();

export const reportIncidentSchema = z.object({
  // Chosen by the phone, so a report can be resent until it gets through
  // without raising a second SOS.
  id: incidentIdSchema.optional(),
  startedAt: pastTime.optional(),
  threatType: z.string().min(1),
  aiSummary: z.string().max(2000).optional(),
  latitude: z.number().min(-90).max(90).optional(),
  longitude: z.number().min(-180).max(180).optional(),
  locationAt: pastTime.optional(),
  locationAccuracy: z.number().min(0).optional(),
  batteryPercent: z.number().int().min(0).max(100).optional(),
});
export type ReportIncidentInput = z.infer<typeof reportIncidentSchema>;

// Partial by design — a location ping and a new AI-analyzed summary happen
// at different moments and shouldn't require re-sending fields the caller
// doesn't have a fresh value for.
// Even an empty one means something: her phone is still on and connected.
export const updateIncidentSchema = z.object({
  threatType: z.string().min(1).optional(),
  aiSummary: z.string().max(2000).optional(),
  latitude: z.number().min(-90).max(90).optional(),
  longitude: z.number().min(-180).max(180).optional(),
  locationAt: pastTime.optional(),
  locationAccuracy: z.number().min(0).optional(),
  batteryPercent: z.number().int().min(0).max(100).optional(),
});
export type UpdateIncidentInput = z.infer<typeof updateIncidentSchema>;

// Only the person who started an SOS can end it.
export const updateIncidentStatusSchema = z.object({
  status: z.enum(['RESOLVED', 'CANCELLED']),
  endedAt: pastTime.optional(),
});
export type UpdateIncidentStatusInput = z.infer<typeof updateIncidentStatusSchema>;

// A guardian speaks only for themselves. SAFE is what they believe: it is
// shown to her and to the other guardians, and doesn't end the SOS.
export const respondToAlertSchema = z.object({
  response: z.enum(['SEEN', 'ON_THE_WAY', 'SAFE']),
});
export type RespondToAlertInput = z.infer<typeof respondToAlertSchema>;
