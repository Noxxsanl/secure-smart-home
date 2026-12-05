"use client";

import { POLL_NOTIFICATIONS_MS, useHomeOverview } from "@shh/api-client/portal";
import { useCurrentHome } from "@shh/auth";

/** Số gợi ý tự động hoá đang chờ của nhà đang chọn (huy hiệu sidebar). */
export function usePendingSuggestionCount(): number {
  const { current } = useCurrentHome();
  const { data } = useHomeOverview(current?.home.id ?? null, POLL_NOTIFICATIONS_MS);
  return data?.pending_suggestions ?? 0;
}
