/** Shared with iOS and Android; stable for a service across sessions and devices. */
export const serviceColors = ['#0F766E', '#2563EB', '#7C3AED', '#BE185D', '#B45309', '#15803D', '#4338CA', '#B91C1C'];
export function defaultServiceColor(id: string): string {
  return serviceColors[(parseInt(id.slice(0, 2), 16) || 0) % serviceColors.length]!;
}
export function colorServices<T extends { id: string; color?: string }>(services: T[], previous: { id: string; color?: string }[] = []): (T & { color: string })[] {
  return services.map(service => ({ ...service, color: service.color ?? previous.find(old => old.id.toLowerCase() === service.id.toLowerCase())?.color ?? defaultServiceColor(service.id) }));
}
