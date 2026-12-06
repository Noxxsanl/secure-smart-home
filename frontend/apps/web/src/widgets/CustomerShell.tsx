"use client";

import { NotificationBell, ShellFrame } from "@shh/ui";
import { HomeSwitcher, ROLE_LABELS, useAuth } from "@shh/auth";
import { AssistantLauncher } from "@shh/ai";
import { usePendingSuggestionCount } from "@shh/automation";
import { useHomeNotifications } from "@shh/notifications";
import { NAV_SECTIONS, ROUTE_LABELS } from "@/config/nav/customer";
import { CUSTOMER } from "@/config/portals";

// Khung cổng khách: chọn nhà (@shh/auth), chuông thông báo theo nhà (@shh/notifications),
// huy hiệu gợi ý tự động hoá đang chờ (@shh/automation), nút Trợ lý AI giọng nói/chữ (@shh/ai).
export default function CustomerShell({ children }: { children: React.ReactNode }) {
  const { user, logout } = useAuth();
  const { notifications, unreadCount, markRead, markAllRead } = useHomeNotifications();
  const pendingSuggestions = usePendingSuggestionCount();

  return (
    <ShellFrame
      brandName={CUSTOMER.name}
      sections={NAV_SECTIONS}
      routeLabels={ROUTE_LABELS}
      badges={{ unreadNotifications: unreadCount, pendingSuggestions }}
      account={user ? { displayName: user.display_name, roleLabel: ROLE_LABELS[user.role] } : null}
      onLogout={() => void logout()}
      headerActions={
        <>
          <HomeSwitcher />
          <AssistantLauncher />
          <NotificationBell
            notifications={notifications}
            unreadCount={unreadCount}
            onMarkRead={markRead}
            onMarkAllRead={markAllRead}
            viewAllHref="/notifications"
          />
        </>
      }
    >
      {children}
    </ShellFrame>
  );
}
